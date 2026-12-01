# PR 7.1 — `minSupportedBuild = 8` Gate & Manifest Patch Helper

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Lock down unit test coverage for the `minSupportedBuild = 8` forced-update gate (`decideUpdate`) and provide a tested Node helper (`tool/patch_manifest_min_build.mjs`) so the owner can republish `/app/android/version.json` with `minSupportedBuild: 8` without rebuilding APKs or touching signing/`applicationId`, before `PR 7.2` tightens `firestore.rules`.

**Architecture:** `decideUpdate` (`lib/domain/app_update.dart`) requires `installPrompt == true`, `installApkBuild > currentBuild`, `manifest.build == installApkBuild`, and valid release URLs before evaluating `currentBuild < manifest.minSupportedBuild`. Therefore, code tests + manifest helper ship in `PR 7.1`, followed by **Owner Checklist A** in [HANDOFF.md](HANDOFF.md#checklist-a--pr-71-live-steps-must-complete-before-pr-72-merges).

**Tech Stack:** Dart (`test/app_update_test.dart`), Node.js (`tool/patch_manifest_min_build.mjs`, `node:test`), `tool/publish_hosting_file.js`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7.1`, `Q6`), `origin/main` @ `4d2b350` (`1.0.7+8`).

## Global Constraints
- **Branch:** `chore/p7-1-min-supported-build` (clean worktree off `origin/main`).
- **HARD STOP:** Do **not** run Owner Checklist A steps yourself (GitHub variable `APK_MIN_SUPPORTED_BUILD`, live `settings/features`, or `/app/android/version.json`). `PR 7.2` must **not** merge until the owner confirms Checklist A is live.
- **Protected areas:** Do not modify `applicationId`, Android signing, `APK_HOST`, or `.github/workflows/android.yml` signing steps.
- **ADR / Docs:** Record `next available ADR` in [STATUS.md](STATUS.md) upon merge.

## Review Focus
1. **Double-gate proof:** `test/app_update_test.dart` explicitly proves `decideUpdate` returns `UpdateDecision.none` when `installApkBuild < 8` even if `minSupportedBuild == 8`, and returns `isForced: true` when `installApkBuild == 8 && currentBuild == 7`.
2. **Manifest integrity:** `patch_manifest_min_build.mjs` validates `1 <= minSupportedBuild <= manifest.build` and preserves `version`, `build`, `certSha256`, and `apks` hashes/sizes untouched.
3. **Zero live side effects:** No production Hosting or Firestore writes occur during PR execution or CI.

---

### Task 1: Add `minSupportedBuild = 8` Regression Tests (`test/app_update_test.dart`)

**Files:**
- Modify: `test/app_update_test.dart` (locate `decideUpdate` test group)

- [ ] **Step 1: Write failing unit tests in `test/app_update_test.dart`**

Add cases verifying:
1. `currentBuild: 7`, `installApkBuild: 8`, `manifest.build: 8`, `manifest.minSupportedBuild: 8`, `installPrompt: true` → `hasUpdate == true`, `isForced == true`.
2. `currentBuild: 8`, `installApkBuild: 8`, `manifest.build: 8`, `manifest.minSupportedBuild: 8` → `UpdateDecision.none`.
3. `currentBuild: 7`, `installApkBuild: 7`, `manifest.build: 8`, `manifest.minSupportedBuild: 8` → `UpdateDecision.none` (documents why live `settings/features.installApkBuild = 8` is mandatory).

- [ ] **Step 2: Run test to verify**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/app_update_test.dart`
Expected: PASS (or FAIL if fixture needs adjustment, then fix test fixture).

---

### Task 2: Add `tool/patch_manifest_min_build.mjs` Helper & Tests

**Files:**
- Create: `tool/patch_manifest_min_build.mjs`
- Create: `tool/patch_manifest_min_build.test.mjs`

**Interfaces:**
- Exports `patchManifestMinBuild(manifestJson, minSupportedBuild)` returning updated manifest object (validates integer `1 <= minSupportedBuild <= manifest.build`, throws on invalid/missing `apks` or `certSha256`).
- CLI: `node tool/patch_manifest_min_build.mjs <in.json> <minSupportedBuild> [out.json]`.

- [ ] **Step 1: Write failing Node test (`tool/patch_manifest_min_build.test.mjs`)**

Test: valid `1.0.7+8` manifest patched from `minSupportedBuild: 1` to `8` preserves `apks`, `certSha256`, `version`, `build`; rejects `minSupportedBuild: 0`, `minSupportedBuild: 9` (`> build`), or missing `certSha256`.

- [ ] **Step 2: Run test to verify it fails**

Run: `node --test tool/patch_manifest_min_build.test.mjs`
Expected: FAIL (`tool/patch_manifest_min_build.mjs` not found).

- [ ] **Step 3: Implement `tool/patch_manifest_min_build.mjs`**

Implement `patchManifestMinBuild` and CLI entrypoint cleanly.

- [ ] **Step 4: Run verification, sync docs, and commit**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/app_update_test.dart && node --test tool/patch_manifest_min_build.test.mjs`
Update `docs/memory-bank/11-open-tasks.md`, `documentation/operations.md`, and [STATUS.md](STATUS.md) (`next available ADR`).
Commit with explicit `git add` pathspecs.
