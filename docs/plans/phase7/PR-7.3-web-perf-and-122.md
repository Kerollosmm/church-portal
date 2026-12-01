# PR 7.3 — Web Cold-Load Perf, `_col` Watchdog & `#122` Chunk Recovery

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Cut unused `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags on public pages, fix `fetchpriority` contention in `web/index.html`, generalize `guardTimeSensitive` to `_col` collections (`facilities`, etc.) so slow networks show Retry instead of hanging or flashing fake seed data (`ADR-038`), and fix `#122` hanging deferred chunk spinner.

**Architecture:** `firebase_core_web` 4.1.0 loads `firebase-firestore-pipelines.js` on boot, so that preload stays. Replacing `_guard` (`guardSeeded`) on `_col` with generalized `guardTimeSensitive` prevents `guardSeeded` from swallowing `TimeoutException` or falsely confirming `seed` as live data. `DeferredLoader` bounds reload wait to 4 s and scopes `sessionStorage` reload tracking to the active bundle hash.

**Tech Stack:** HTML (`web/index.html`), Dart (`ContentRepository`, `DeferredLoader`, `deferred_chunk_*`), `flutter test`, `tool/check_web_bundle.mjs`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7.3`, `#122`, `Q7`), `origin/main` @ `4d2b350`.

## Global Constraints
- **Prerequisite:** `PR 7.2` merged and Owner Checklist B (`403`) verified.
- **Branch:** `perf/p7-3-web-perf-and-122`.
- **Keep Sentry eager:** Do **not** defer `sentry_flutter` from line 1 of `main()`.
- **Keep `firebase-firestore-pipelines.js` preload:** Only remove `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks, `0` new deferred public routes.

## Review Focus
1. **No fake seed confirmation:** `_col` on cold 8 s stall emits `TimeoutException` (not `seed.facilities` as confirmed live data); `seed` emits only when `gate.markerAbsent == true`.
2. **Warm cache `0 ms` emit & empty live list:** Non-empty cache emits immediately; genuinely empty live server `[]` still renders `EmptyState`.
3. **No infinite `#122` spinner:** Blocked `location.reload()` falls through after 4 s to `ErrorState`, and stale-chunk Retry triggers `location.reload()` rather than re-running `widget.loadLibrary()`.

---

### Task 1: Trim Unused `modulepreload` Tags & Fix `fetchpriority` (`web/index.html`)

**Files:**
- Modify: `web/index.html` (locate `modulepreload`, `hero_poster.webp`, `flutter_bootstrap.js`)
- Modify: `test/pagespeed_test.dart` (locate `preconnections and pinned boot preloads`)

- [ ] **Step 1: Update `test/pagespeed_test.dart` expectations first**

Assert `web/index.html` contains `firebase-app.js` and `firebase-firestore-pipelines.js` `modulepreload`s, does **not** contain `firebase-auth.js` or `firebase-app-check.js` `modulepreload`s, has `fetchpriority="high"` on `flutter_bootstrap.js`, and does **not** put `fetchpriority="high"` on the hidden `display:none` `hero_poster.webp` `<img>`.

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/pagespeed_test.dart`
Expected: FAIL.

- [ ] **Step 3: Edit `web/index.html` and re-run `test/pagespeed_test.dart`**

Remove `firebase-auth.js` and `firebase-app-check.js` `modulepreload` tags; remove `fetchpriority="high"` from hidden `display:none` poster `<img>`; add `fetchpriority="high"` to `<script src="flutter_bootstrap.js" ...>`.
Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/pagespeed_test.dart`
Expected: PASS.

---

### Task 2: Generalize `guardTimeSensitive` to `_col` (`lib/data/content_repository.dart`)

**Files:**
- Modify: `lib/data/content_repository.dart` (locate `_col` and `_watchTimeSensitiveCol`)
- Modify: `test/stream_watchdog_test.dart`

- [ ] **Step 1: Write failing tests in `test/stream_watchdog_test.dart`**

Cover `_col` (`facilities` / `alerts`):
1. Warm non-empty cache emits immediately (`0 ms`).
2. Cold empty cache stalling `> 8 s` emits `TimeoutException` (`ErrorState` + Retry) while keeping the listener subscribed for automatic recovery when server data arrives.
3. Unseeded DB (`gate.markerAbsent == true`) still falls back to `seed`.
4. Server-confirmed empty `[]` emits `[]` (`EmptyState`).

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/stream_watchdog_test.dart`
Expected: FAIL.

- [ ] **Step 3: Back `_col` with generalized `_watchTimeSensitiveCol` / `guardTimeSensitive`**

Update `_col` to use `snapshots(includeMetadataChanges: true)` + `guardTimeSensitive` (replacing `_guard` so `onMissError` is never swallowed into `seed`). Confirm `AlertBanner` still ignores errors silently on `HomePage`.
Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/stream_watchdog_test.dart`
Expected: PASS.

---

### Task 3: Fix `#122` Deferred Chunk Reload Hang (`DeferredLoader`)

**Files:**
- Modify: `lib/ui/widgets/deferred_loader.dart` (`_DeferredLoaderState._load`, `_retry`)
- Modify: `lib/ui/widgets/deferred_chunk_policy.dart`, `lib/ui/widgets/deferred_chunk_reload_web.dart`, `lib/ui/widgets/deferred_chunk_reload.dart`
- Create/Modify: `test/deferred_loader_test.dart`

- [ ] **Step 1: Write failing tests in `test/deferred_loader_test.dart`**

Verify: (a) when `reloadStaleDeferredChunk` triggers, waiting falls through after timeout to `ErrorState` instead of hanging forever; (b) reload flag is scoped to the bundle identifier so a later deploy can auto-reload once; (c) Retry on a `'not loaded'` mismatch invokes page reload instead of `widget.loadLibrary()`.

- [ ] **Step 2: Run test to verify it fails**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/deferred_loader_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement bounded reload + bundle-scoped flag + reload-on-stale-retry**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/deferred_loader_test.dart`
Expected: PASS.

---

### Task 4: Full Gate, Bundle Check & Docs Sync

- [ ] **Step 1: Run full verification and record bundle size**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Record before/after `main.<hash>.dart.js` gzip bytes (`<= 1,399,000 B`).
Update `docs/memory-bank/03-architecture.md`, `06-features.md`, `10-decisions-and-history.md` (`next available ADR`), `11-open-tasks.md`, `documentation/`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs.
