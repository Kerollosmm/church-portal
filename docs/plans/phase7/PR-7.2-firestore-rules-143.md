# PR 7.2 — `#143` PR 1b Firestore Rules Tightening

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tighten `firestore.rules` so unauthenticated reads (`get` and `list`) deny `visible == false` (or `active == false` on `seasons`) and soft-deleted (`deletedAt != null`) documents across all 11 content collections and `pages`, closing `#143` while keeping `isAdmin()` full access and staying under the 1,000-expression rules budget.

**Architecture:** PR `#209` (`publicContentQuery` in `lib/data/content_repository.dart`) already filters public queries with `visible == true` (`active == true` for `seasons`) and `deletedAt == null`. Tightening `allow read` in `firestore.rules` with literal field checks aligns with Firestore's static `list` query planner.

**Tech Stack:** Firestore Security Rules, `@firebase/rules-unit-testing` (`tool/rules_test/rules.test.mjs`).

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7.2`, `#143`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD PREREQUISITE:** Owner must have confirmed [HANDOFF.md Checklist A](HANDOFF.md#checklist-a--pr-71-live-steps-must-complete-before-pr-72-merges) (`PR 7.1` live gate) is complete **before merging** this PR.
- **Branch:** `fix/p7-2-firestore-rules-143`.
- **Literal fields for static `list` planner:** Never use `.get('deletedAt', null)` or bracket indexing `resource.data[...]` in public read rules; split `match /seasons/{docId}` into its own block if a ternary fails emulator `list` tests.
- **`alerts` uses `visible`, NOT `active`:** Draft alerts (`active: false, visible: true, deletedAt: null`) must stay publicly readable by `publicContentQuery`.
- **Protected areas:** Keep `col in contentCollections()` before `isAdmin()`; keep `/media/{mediaId}` `allow get: if true`, `/settings/{docId}` public reads, and App Check enforcement unchanged.

## Review Focus
1. **Static `list` planner:** Public `publicContentQuery` (`where('visible', '==', true).where('deletedAt', '==', null)`) succeeds even when hidden and soft-deleted docs exist in the same collection.
2. **Draft `alerts` regression guard:** `alerts` with `active: false, visible: true, deletedAt: null` succeeds on public `list` and `get`.
3. **Missing `deletedAt` rejected:** A doc with `visible: true` and no `deletedAt` key is denied to public reads.
4. **1,000-expression budget:** All existing worst-case write suites in `tool/rules_test/rules.test.mjs` remain green.

---

### Task 1: Add Failing `#143` Read-Gating Emulator Tests (`tool/rules_test/rules.test.mjs`)

**Files:**
- Modify: `tool/rules_test/rules.test.mjs` (locate `#143: new docs carry explicit visible + deletedAt: null`)

- [ ] **Step 1: Write failing emulator tests in `tool/rules_test/rules.test.mjs`**

Test for unauthenticated client (`pub`) vs `isAdmin()` across `liturgies`, `priests`, `alerts`, `facilities`, `categories`, `entries`, `pages`, and `seasons`:
1. `pub` `get` and unfiltered `list` **fail** (`PERMISSION_DENIED`) when `visible: false, deletedAt: null` (`active: false` for `seasons`), when `deletedAt: Timestamp.now()`, or when `deletedAt` key is missing.
2. `pub` filtered `list` (`where('visible', '==', true).where('deletedAt', '==', null)`, and `active == true` for `seasons`) **succeeds** even with hidden/soft-deleted docs present.
3. `alerts`: `active: false, visible: true, deletedAt: null` **succeeds** for `pub` filtered `list` and `get`.
4. `isAdmin()` **succeeds** on `get` and unfiltered `list` of hidden and soft-deleted docs.

- [ ] **Step 2: Run emulator tests to verify they fail**

Run: `(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)`
Expected: FAIL (public `get` and bare `list` on hidden/deleted docs currently succeed).

---

### Task 2: Tighten `firestore.rules` Read Rules

**Files:**
- Modify: `firestore.rules` (locate `match /{col}/{docId}` and `match /pages/{docId}` near `contentCollections()`)

- [ ] **Step 1: Update `allow read` on `contentCollections()` and `/pages/{docId}`**

- For `pages`: `allow read: if isAdmin() || (resource.data.visible == true && resource.data.deletedAt == null);`
- For `seasons`: split into `match /seasons/{docId}` (or test ternary in emulator) with `allow read: if isAdmin() || (resource.data.active == true && resource.data.deletedAt == null);` and keep existing `validSeason` write rules.
- For remaining `contentCollections()` (`col != 'seasons'`): `allow read: if col in contentCollections() && (isAdmin() || (resource.data.visible == true && resource.data.deletedAt == null));`.

- [ ] **Step 2: Run full rules emulator suite**

Run: `(cd tool/rules_test && npm test)`
Expected: PASS (all suites green, within 1,000-expression budget).

---

### Task 3: Full Verification & Docs Sync

- [ ] **Step 1: Run full local gate & sync docs**

Run: `NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && python3 tool/gen_seed.py && git diff --exit-code -- assets/seed/seed.json tool/retired_seed_ids.json tool/known_seed_ids.json`
Update `docs/memory-bank/05-firebase.md`, `10-decisions-and-history.md` (`next available ADR`), `11-open-tasks.md`, `documentation/operations.md`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs. *(After merge & deploy, owner runs [HANDOFF.md Checklist B](HANDOFF.md#checklist-b--pr-72-live-rest-403-check).)*
