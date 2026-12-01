# PR 7C — First Phone Screen (`#115`, `#116` Out of Plan)

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the inner spaces inside the hero verse Arabic guillemets (`'«${shown.text}»'` instead of `'« ${shown.text} »'`) in `lib/ui/pages/home_page.dart` (`#115`) so the closing `»` never wraps onto its own line on narrow phones.

**Architecture:** String formatting change in `HomePage` hero verse widget + widget test assertion. `#116` (headless-only seal logo) remains **open** on GitHub labelled `needs-device-repro` and is explicitly **out of this plan**.

**Tech Stack:** Flutter (`lib/ui/pages/home_page.dart`), `flutter test`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7C`, `#115`, `Q2`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `fix/p7c-first-phone-screen`.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Flush guillemets:** Arabic hero verse renders `«{text}»` without inner spaces; English continues to render `“{text}”`.
2. **Test parity:** Any existing hero-verse widget test asserting `'« '` is updated and verified at `320 px` / `390 px`.

---

### Task 1: Fix Hero Verse Guillemets (`#115`)

**Files:**
- Modify: `lib/ui/pages/home_page.dart` (locate `shown.rtl ? '« ${shown.text} »'`)
- Modify: `test/` (any widget test asserting `'« ${...} »'`)

- [ ] **Step 1: Write failing widget test asserting `«...»` without inner spaces**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/daily_verse_test.dart`
Expected: FAIL on inner-space check.

- [ ] **Step 2: Update `home_page.dart` to `'«${shown.text}»'` and re-run**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/10-decisions-and-history.md` (`next available ADR`) and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs.
