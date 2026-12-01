# PR 7E — Muse Admin Bugs, `#158` Survivors & `#172` Closeout

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the 3 confirmed Muse admin bugs using test-first reproduction (`/fix-bug`) — (1) date-time picker time-cancel behavior in `doc_editor.dart`, (2) FAB overlap on `_categoriesBody` and elevated-Undo clearance in `collection_list.dart`, (3) priest cross-group drag guard and `order: null` sorting in `collection_list.dart` — triage/fix the ~6 remaining `#158` survivors, and close `#158` and `#172` after live verification.

**Architecture:** Reproduces each Muse bug in widget/unit tests before editing. Preserves `reorderBase` (`1000` for departed priests) while preventing `order: null` serving priests from sorting after departed priests and blocking cross-status drags in `ReorderableListView.builder`.

**Tech Stack:** Flutter (`doc_editor.dart`, `collection_list.dart`, `features_editor.dart`, `contact_admin.dart`, `admin_schema.dart`), `flutter test`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7E`, `#158`, `#172`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `fix/p7e-admin-polish-audit-closeout`.
- **Verify each `#158` survivor before editing:** Drop any item that no longer reproduces on `main`.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Priest reorder:** `sortAdminDocs` groups serving vs departed priests cleanly even with `order: null`; `onReorderItem` blocks cross-status drags; `moveUp`/`moveDown` arrows work on every row.
2. **FAB overlap:** `_categoriesBody` includes `_listBottomPadding(context)` and elevated-Undo FAB clearance keeps last-card footer buttons tappable at `320`/`390`/`400`/`1400` px.
3. **Date-time picker cancel:** Cancelling `showTimePicker` after `showDatePicker` behaves predictably (either preserves existing time / uses default with clear notice, or warns instead of silently discarding).

---

### Task 1: Fix the 3 Confirmed Muse Admin Bugs (TDD)

**Files:**
- Modify: `lib/ui/admin/doc_editor.dart` (`_pick` for `FieldType.dateTime`)
- Modify: `lib/ui/admin/collection_list.dart` (`_categoriesBody`, `_listBottomPadding`, `sortAdminDocs`, `onReorderItem`)
- Modify: `test/admin_collection_list_test.dart`, `test/doc_editor_test.dart`

- [ ] **Step 1: Write failing reproduction tests for all 3 Muse admin bugs**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/admin_collection_list_test.dart test/doc_editor_test.dart`
Expected: FAIL.

- [ ] **Step 2: Implement fixes and re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/admin_collection_list_test.dart test/doc_editor_test.dart`
Expected: PASS.

---

### Task 2: Triage & Fix `#158` Survivors

**Files:**
- Inspect & modify only verified survivors: `lib/router.dart` (`/donations` slug check), `lib/ui/admin/features_editor.dart` (duplicate Save FAB + `errorReporting` concurrent-toggle nuance), `lib/ui/admin/contact_admin.dart` (duplicate Save FAB), `lib/ui/admin/admin_schema.dart` (dead `verse*` fields / `alerts` `active` vs `visible` clarity), `lib/ui/admin/collection_list.dart` (page-duplicate cover image preservation).

- [ ] **Step 1: Verify each of the ~6 survivors with failing tests, fix confirmed ones, and document any closed/rejected items**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub`
Expected: PASS.

---

### Task 3: Full Verification, Docs Sync & `#158`/`#172` Closeout

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/07-admin-dashboard.md`, `10-decisions-and-history.md` (`next available ADR`), `11-open-tasks.md`, `documentation/`, and [STATUS.md](STATUS.md). *(After deploy & live verify, close `#158` and `#172` on GitHub linking all fixing PRs.)*
