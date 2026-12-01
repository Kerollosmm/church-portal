# PR 7D-1 — Contact Form 10 s Throttle Retry (`#111`) & `#119` Closeout

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prevent a concurrent visitor's contact submission from being dropped by the global 10 s `meta/contact_rate` cooldown (`#111`) using a zero-rules client once-retry after 11 s with a fresh message ID, and live-verify/close `#119` (`/notices` → `/notifications` while `push == true`).

**Architecture:** Keep `firestore.rules` untouched (no sharded rate docs). When an online `submitContact` call fails with `permission-denied` (indicating a concurrent `meta/contact_rate` 10 s collision), `ContactPage` preserves the form text, shows «جارٍ الإرسال…», waits 11 s, and retries once with a **new** message document ID (required by `lastMsgId` rule to prevent duplicates).

**Tech Stack:** Dart/Flutter (`content_repository.dart`, `contact_page.dart`, `l10n.dart`), Firestore emulator (`rules.test.mjs` if needed for verification).

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7D-1`, `#111`, `#119`, `Q5`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `fix/p7d1-contact-throttle`.
- **No `firestore.rules` changes & no sharded rate docs (`Q5`).**
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Fresh message ID on retry:** The 11 s retry generates a new Firestore doc ID so `lastMsgId` validation succeeds and never duplicates.
2. **Draft preservation & once-only bound:** Form text stays intact during the 11 s wait and if the single retry still fails; never loops.
3. **`#119` live verify:** Confirm `/notices` redirects to `/notifications` with `push == true` on live before closing `#119`.

---

### Task 1: Implement 11 s Client Once-Retry on `permission-denied` (`#111`)

**Files:**
- Modify: `lib/ui/pages/contact_page.dart` (`_submit`), `lib/data/content_repository.dart` (`submitContact`)
- Modify: `test/contact_page_test.dart` (or `test/contact_queue_test.dart`)

- [ ] **Step 1: Write failing widget/unit test**

Simulate online `submitContact` throwing `FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')` on attempt 1 and succeeding on attempt 2 with a distinct message ID after 11 s (using `FakeAsync` / injectable delay), asserting form text is preserved and only 1 retry occurs.

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/contact_page_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement 11 s once-retry with fresh doc ID and re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/contact_page_test.dart`
Expected: PASS.

---

### Task 2: Full Verification, Docs Sync & `#119` Closeout

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/06-features.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md). *(Live-verify `/notices` → `/notifications` before closing `#119` on GitHub.)*
