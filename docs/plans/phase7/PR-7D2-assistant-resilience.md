# PR 7D-2 — Assistant Resilience (`#117`, `#123`–`#126`)

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminate the `/ask` unavailable dead end (`#117`) by offering Call / WhatsApp / «تواصل معنا» actions, stop burning the visitor's 3/day quota on failed requests, cap client/Worker payload sizes (`#123`), add transient `500` backoff retry (`#124`), ignore/cancel background-tab timeouts (`#125`), and refresh/retry once on invalid App Check tokens (`#126`) without loosening App Check enforcement.

**Architecture:** Fixes span `lib/domain/assistant_conversation.dart`, `lib/data/assistant_model_io.dart`, `lib/ui/pages/assistant_page.dart`, and `tool/assistant_worker.js`. `limiter.record(now)` moves to execute **only after** `_generate()` returns a usable answer/refusal/sourceSearch, and `isRetryableAssistantError` excludes `413` / `too_large` / `forbidden` / `bad_request`.

**Tech Stack:** Dart/Flutter (`assistant_conversation.dart`, `assistant_model_io.dart`, `assistant_page.dart`), Cloudflare Worker (`tool/assistant_worker.js`).

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7D-2`, `#117`, `#123`–`#126`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `fix/p7d2-assistant-resilience`.
- **Do NOT weaken App Check enforcement** (`#126`).
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Quota fairness:** Failed requests (`413`, `500`, timeout, App Check) never decrement the visitor's 3/day limit.
2. **No `413` retry amplification (`#123`):** Client trims history/grounding before POST, `assistant_worker.js` checks UTF-8 byte length (`TextEncoder`), `assistant_model_io.dart` bounds response body read, and `413`/`too_large` never retries.
3. **Background timeout (`#125`) & App Check (`#126`):** Backgrounded tab timeouts are not sent to Sentry; invalid App Check refreshes token and retries once.

---

### Task 1: `/ask` Unavailable Contact Actions (`#117`)

**Files:**
- Modify: `lib/ui/pages/assistant_page.dart` (unavailable state widget)
- Modify: `test/assistant_page_test.dart`

- [ ] **Step 1: Write failing widget test asserting Call, WhatsApp, and «تواصل معنا» buttons appear when `/ask` is unavailable**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/assistant_page_test.dart`
Expected: FAIL.

- [ ] **Step 2: Add contact action buttons using existing church settings & re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/assistant_page_test.dart`
Expected: PASS.

---

### Task 2: Quota Fairness, `413` Payload Cap, `500` Retry, Background Timeout & App Check Refresh (`#123`–`#126`)

**Files:**
- Modify: `lib/domain/assistant_conversation.dart` (`limiter.record`, `isRetryableAssistantError`, transient `500` retry, App Check refresh retry, background lifecycle handling)
- Modify: `lib/data/assistant_model_io.dart` (bounded response body read timeout)
- Modify: `tool/assistant_worker.js` (UTF-8 byte length check for `maxBodyBytes`)
- Modify: `test/assistant_conversation_test.dart`, `tool/assistant_worker.test.mjs`

- [ ] **Step 1: Write failing unit tests for all 4 failure modes (`#123`–`#126`)**

Test: (a) failed turn does not consume `limiter` quota; (b) `413` / `too_large` is non-retryable and payload is capped client-side; (c) transient `500` retries once with backoff without error state if retry succeeds; (d) backgrounded timeout is ignored (no Sentry capture); (e) invalid App Check refreshes token (`getToken(true)`) and retries once.

- [ ] **Step 2: Run tests to verify they fail**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/assistant_conversation_test.dart && node --test tool/assistant_worker.test.mjs`
Expected: FAIL.

- [ ] **Step 3: Implement fixes and re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/assistant_conversation_test.dart && node --test tool/assistant_worker.test.mjs`
Expected: PASS.

---

### Task 3: Full Verification & Docs Sync

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && node --test web/*.test.mjs tool/*.test.mjs && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/06-features.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs.
