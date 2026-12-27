# Phase 24 — Status Tracker

> **Baseline:** `origin/main` @ `e4e2f603` (PRs `#531`–`#539` merged; Latest ADR: `ADR-243`).
> **Status:** Approved Plan (`PR-24.8` in progress on `docs/phase24-plan`; Wave 1 ready after PR merge).
> **Scope:** 8 logical PRs / 9 execution PRs across 5 waves (Wave 0 docs, 4 Lane A, 4 Lane B).
> **ADR Policy:** Assigned at merge (next after `ADR-243`); never pre-reserved.

---

## 1. Owner Gates

- [x] **Decision 1 (`POST /push-queue` `3127fa3c` / `4e0f1688`):** Drop Anonymous Firebase Auth; ship only synchronous isolate-local quota reservation + monotonic `PUSH_KV` commit in `PR-24.7a`. Park HMAC/PoW challenge for Phase 25+ if abuse occurs.
- [x] **Decision 2 (Tightened Cut & `5b00c0f5`):** Lock 8 logical PRs (`PR-24.7` split into `24.7a` + `24.7b` before one `npx wrangler deploy`). Drop `d4671d32`; defer `contact_receipts/{id}`, secondary perf/grounding, `bdfe84c5`, Loop 17. Keep `5b00c0f5` in Phase 27 with `4cb7651d` and `c15ba995`.
- [x] **Decision 3 (Defensive `/donations` & `38e1a1ed`):** Approve isolated Lane B `PR-24.5` and `PR-24.6` (`6c43f2c1` with `changed.hasOnly(['order', 'updatedAt', 'updatedBy'])`, `38e1a1ed` safe asymmetric rule tolerating legacy `refs: null` non-donation docs) with zero `/donations` payment/copy/seed edits.
- [x] **Decision 4 (Live Deploy & Branch Sync):** Confirmed `PR-23.3` and `PR-23.7` deployed live. Merging `PR-24.6` (after `PR-24.3`) triggers `deploy.yml` `deploy-rules`; single manual `npx wrangler deploy` after `PR-24.7b`. Owner handles `dev` and PR `#540` separately.
- [ ] **Merge Gate (`PR-24.5`):** Owner confirms zero `/donations` payment account, copy, or seed edits before squash-merge.
- [ ] **Deploy Gate (`PR-24.6`):** Owner approves `firestore.rules` diff **after `PR-24.3` is merged**; squash-merge auto-deploys rules via `deploy.yml`. Optional post-deploy hygiene: Owner Orphan Sweep in `/admin` for legacy `refs: null` media (`38e1a1ed`).
- [ ] **Deploy Gate (`PR-24.7a` + `PR-24.7b`):** Owner approves both PRs, then runs **one** manual `npx wrangler deploy` after `PR-24.7b` merges.
- [ ] **External Sync (Non-Blocking):** Owner fast-forwards `dev` (`89d65e10` -> `e4e2f603`) and rebases PR `#540` (`156a035d`).

---

## 2. Execution Table

| PR | Wave | Lane | Branch | Est. Lines | Bundle Delta | Read-Cost / Quota | Status | PR / SHA | ADR | Notes |
| :--- | :--- | :--- | :--- | ---: | :--- | :--- | :--- | :--- | :--- | :--- |
| `PR-24.8` | Wave 0 | Docs | `docs/phase24-plan` | docs | `0 B` | `0` | In Progress | local | — | Plan packet + re-baselined `ROADMAP.md` + archive |
| `PR-24.1` | Wave 1 | Lane A | `fix/p24-1-public-leaks-updater-assets` | ~105L | `-389,982 B` static | `0` | In Review | — | at merge | `b66562a0` (`+30be3bf9`), `4fee59d6`, `d5fbafc4` |
| `PR-24.2` | Wave 1 | Lane A | `fix/p24-2-seasons-safety-wedding-lockouts` | ~115L | `0 B` | `0` | In Review | — | at merge | `d2087574`, `15dbbb4e` (client), `70571845` (`+f8fea6a9`) |
| `PR-24.3` | Wave 1 | Lane A | `fix/p24-3-admin-revisions-drafts-seasons` | ~120L | `0 B` | `+1+N` move, `+1` rb | In Review | #544 | at merge | Depends on `PR-24.2`; MUST merge before `PR-24.6`; `>400` fallback rollback covers `plan.docs` only (not earlier liturgy chunks) |
| `PR-24.4` | Wave 2 | Lane A | `fix/p24-4-admin-concurrency-lockout-restore` | ~150L | `0 B` | `0` | In Review | — | at merge | `c142d541`, `033bbdc9`, `208600e5` |
| `PR-24.5` | Wave 2 | Lane B | `fix/p24-5-donations-numerals-trash-guard` | ~35L | `0 B` | `0` | In Review | — | at merge | Depends on `PR-24.4`; owner-approved zero data edit |
| `PR-24.6` | Wave 3 | Lane B | `fix/p24-6-firestore-rules-hardening` | ~96L | `0 B` | `+0` (`<= 7/10`) | In Review | pending | `ADR-TBD (PR-24.6)` | Depends on `PR-24.3` (`#544`); merge auto-deploys rules |
| `PR-24.7a` | Wave 4 | Lane B | `fix/p24-7a-worker-quota-auth-sentry` | ~198L net | `0 B` | Workers Free | In Review | pending | `ADR-TBD (PR-24.7a)` | No deploy until `PR-24.7b` also merges |
| `PR-24.7b` | Wave 4 | Lane B | `fix/p24-7b-worker-pagination-cron4-grounding` | ~255L | `0 B` | `<= 45` subreqs | Planned | — | at merge | Depends on `PR-24.7a`; single `npx wrangler deploy` |

---

## 3. Critical Verification Tracker

- [x] `PR-24.1`: `alertsProvider`, `priestsProvider`, `saintsProvider`, `newsArchivePage` (Firestore + Seed), and `sitemap.dart` exclude test/draft/placeholder records; `AboutPage` filter retained as defense-in-depth (`test/ui_design_audit_cleanup_test.dart:182-209`); `Alert.fromMap` strips pending placeholders; `app_updater_io.dart` calls `parseAppReleaseManifestJson`, resolves relative URLs against winning manifest `Uri`, rejects `asset.size <= 0` / empty `sha256` / unsafe URLs before cached-file check; `assets/art/church-{800,1000,1200}.webp` deleted + `test/art_assets_guard_test.dart` passes.
- [x] `PR-24.2`: New-season load detaches undated/unrebased drafts with `_wsProgramAutoUnrebased` gating (`season_workspace_test.dart:369-463`) and preserves in-memory `SeasonPrayerDraft.sample` provenance so sample-only replacing seasons remain blocked; removed existing seasonal liturgies emit soft-delete `updates` (`deletedAt` only, preserving prior `visible` on Trash restore), `deletes` empty; `effectiveContactSettings` propagated to `/contact`, `/public-services`, and client-grounded `/ask`; `contact_page.dart` inspects all enabled seasons for future fasts; Android Worker `tool/assistant_grounding.js` untouched (handled in `PR-24.7b`).
- [x] `PR-24.3`: `revisions.dart:_hasDonationBlock` uses `PageBlock.fromStored(block)?.isDonation == true`; `admin_draft_codec.dart` omits `{'pending': true}` map keys (`admin_draft_store_test.dart:134` passes while preserving `baseline['image']` and honoring intentional `'image': null`); `commitSeasonWorkspaceSave` checks `expectedUpdatedAt` via `isStaleDoc`, writes liturgies atomically in `saveDocsFresh` when `<= 400` ops (else rollback), refreshes `_loadedUpdatedAt`; zero new methods on `AdminBackend`.
- [x] `PR-24.4`: `_clearSentLog`, `AdvancedOwnerScreen`, `AssistantAdmin`, and `collection_list.dart:_setVisible` use existing `saveDocsFresh`/`saveDocFresh`/`updateFresh`; `AdminsScreen` rejects `selfUid` and duplicate UIDs, guards `admin-clear-expiry` with `dialogBusy`, prevents concurrent zero-owner lockout via transactional owner-doc reads; `_restoreFromTrash` restores parent category before child entries with row lock; `_reorder` locked; `AdminRepository.reorder` chunked at `<= 400`; new `test/admin/admins_screen_test.dart` passes.
- [x] `PR-24.5`: `_formatMethodCount` uses Western `count.toString()`; 4 `admin_strings.dart:78-87` validation keys use Western digits; `_donationStringKeys` and `donations_page.dart` removed from `test/western_numerals_polish_test.dart`; `_restoreFromTrash` and `SoftDeleteUndo._undoAll` (`undoConflict`) block duplicate active `donations` doc restore/Undo with `restoreDonationsConflict` SnackBar and `_undo.onChanged` syncs `_hasDonationDoc.value`; zero payment account, copy, or seed diffs.
- [x] `PR-24.6` (implementation & emulator tests): `contact_messages` batch uses `<= 7` doc accesses via `let` caching (`settings/features`, `settings/contact`, `getAfter(meta/contact_rate)`); enforces `contactForm != false`, condolence safety override, active subtype/retired exclusion, staged `seasonPreset` `weddingBookingOff` parity; `6c43f2c1` allows `changed.hasOnly(['order', 'updatedAt', 'updatedBy'])`; `38e1a1ed` expands `mediaHasDonationRef` to `pages/donations` and tolerates untouched legacy `refs: null` non-donation media; `validNotifyRow` forbids `\x1f`; `priests.photoUrl` enforces scheme on create/change (keeping unrelated edits to legacy docs working); `validDateOrder` uses `'startsAt' in changed || 'endsAt' in changed`; all worst-case emulator tests pass under `1,000` expressions.
- [ ] `PR-24.6` (merge & deploy gate): `PR-24.3` (`#544`) is already on `main`; pending owner review, squash-merge of PR `#547`, and green `deploy-rules` job.
- [x] `PR-24.7a` (implementation & JS tests; deploy held until `PR-24.7b` merges): Isolate-local quota reservation runs synchronously before async calls in both `assistant_worker.js` and `push_queue_http.js` with monotonic `PUSH_KV` merge (`mem.pending` + `try/finally` rollback in `push_queue_http.js`; `PR-15.1` aligned for upstream-invoked Gemini calls) and zero Firebase Auth added; `assistant_worker.js` prefetches only `asst:jwks` pre-auth (cold-isolate warm-KV = 2 waves; warm-isolate = 1 wave); `_refreshInFlightPromise` + `_refreshStartedAtMs` closes cooldown race and clears in `finally`; `worker_sentry.js` scrubs PII to `ADR-034` parity, fixes `!dsn` ordering and `Boolean(res?.ok)` return; `cf_push_worker.js:21` and `push_sender.js:963` scrub `console.error` (`push_sender.js:963` reports `contact_admin_alert` to Sentry); `tool/worker_sentry.test.mjs` passes.
- [ ] `PR-24.7b`: `firestore_rest.js` uses `pageSize = 300` with bounded pagination, NDJSON fix, finite-number guard, field-path escaping, `client_email`-keyed L1 token cache; `push_daily.js` keeps `:batchWrite` (NOT `:commit`) and bumps `admin_revisions` `pageSize` to `300`; Cron 4 shares a `45`-subrequest ledger and skips grounding when trash ran; `assistant_grounding.js` decodes `\u001f`/`\u001e` blocks (including donation fields) and matches `weddingBookingOff`/fasting parity; `27d29b0b` ships bounded `1x` retry + `GEMINI_FALLBACK_MODEL` allowlist + client fallback/cooldown together; `tool/firestore_rest.test.mjs` passes; single owner `npx wrangler deploy` succeeds.
