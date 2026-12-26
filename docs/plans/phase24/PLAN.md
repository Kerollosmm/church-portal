# Phase 24 — Critical Hardening (Data Loss, Security, Rules & Worker Quotas)

> **Baseline:** `origin/main` @ `e4e2f603` (PRs `#531`–`#539` merged; Latest ADR: `ADR-243`; web bundle ceiling `1,162,000 B` gzip `-9` per `tool/check_web_bundle.mjs`, `0` deferred leaks).
> **Status:** Approved Plan (Ready for Wave 1 Execution; `PR-24.8` in progress on `docs/phase24-plan`).
> **Scope:** 8 logical PRs / 9 execution PRs across 5 waves (Wave 0 docs + 4 Lane A + 4 Lane B; `PR-24.7` split into `PR-24.7a` + `PR-24.7b` under `<= ~400` non-test lines/PR before one manual `npx wrangler deploy`).
> **Sources:** Finalized [concepts_brief.md](concepts_brief.md) (author: Kerollos, 2026-12-26), `loops-1-19-agreed.zip`, and live Stitch workspace `fe2eaa38-1637-4843-928d-1f3019465e99`.
> **ADR Policy:** Assigned at merge (next after `ADR-243`); never pre-reserved in PR titles or specs.

---

## 0. Locked Owner Decisions & Hard Constraints

| Item | Locked Decision / Constraint | Rationale / Source |
| :--- | :--- | :--- |
| **Decision 1 — `POST /push-queue` (`3127fa3c` / `4e0f1688`)** | Drop Anonymous Firebase Auth (`3127fa3c` Sol. A). Ship only synchronous isolate-local quota reservation + monotonic `PUSH_KV` commit in `PR-24.7a`. Park stateless HMAC/PoW challenge for Phase 25+ only if non-browser abuse appears. | Avoids `firebase-auth.js` public-boot leak, `/admin` session collision, `/assistant` anonymous-UID quota bypass, cached-PWA `401` retry loops, and two Worker deploys. |
| **Decision 2 — Tightened Cut & `5b00c0f5`** | Lock 8 logical PRs (`PR-24.1`–`PR-24.8`; `PR-24.7` split into `24.7a` + `24.7b`). Drop `d4671d32`; defer `contact_receipts/{id}`, secondary perf (`37119cac`, `08627de7`, `1e93b7b8`, `c34f7f77`, `94d41701`), secondary grounding, `bdfe84c5`, and Loop 17. Keep `5b00c0f5` (`TopUtilityBar` `1.6x` text-scale cap) in Phase 27 with `4cb7651d` and `c15ba995`. | Ships P0/P1 hardening without stalling behind P2/perf/chrome changes. |
| **Decision 3 — Defensive `/donations` & `38e1a1ed`** | Approve isolated Lane B `PR-24.5` (`6a48eb72` Western numerals only + `c6a54506` single-doc trash guard) and `PR-24.6` (`6c43f2c1` allowing `changed.hasOnly(['order', 'updatedAt', 'updatedBy'])` + `38e1a1ed`). Zero changes to `/donations` payment accounts, copy, or seed data. `38e1a1ed` uses safe asymmetric rule tolerating untouched legacy `refs: null` non-donation media (Owner Orphan Sweep optional post-deploy hygiene). | Protects donations without locking out editors or breaking `AdminRepository.reorder`. |
| **Decision 4 — Live Deploy & Branch Sync** | `PR-23.3` (`703c059f`, `#535`) and `PR-23.7` (`e4e2f603`, `#539`) are already live. Merging `PR-24.6` (strictly after `PR-24.3`) triggers `.github/workflows/deploy.yml` `deploy-rules`. Run **one** manual `npx wrangler deploy` after `PR-24.7b` merges. Owner handles `dev` fast-forward (`89d65e10` -> `e4e2f603`) and PR `#540` (`156a035d`) rebase separately. | Matches live GitHub Actions configuration and prevents PR `#540` from overwriting Phase 23. |
| **Branch, CI & Merge Policy** | Never commit or push to `main`; never force-push. Squash-merge after exact head SHA CI is green (`flutter analyze`, `flutter test`, `tool/rules_test`, `node --test`, `gen_seed.py`, `check_web_bundle.mjs`), CodeScene passes, and SonarCloud duplication `<= 3%`. | `AGENTS.md`, `hark-workflow` |
| **Owner-Only Commands** | `npx wrangler deploy`, `seed_firestore.js --force` (never run by agents or CI). | `AGENTS.md` |
| **Test-Fake Safety (`AdminBackend`)** | Never add any method (abstract or concrete) to `AdminBackend` (`lib/data/admin_repository.dart`) — 4 test classes use `implements AdminBackend`. Reuse existing `saveDocFresh`, `saveDocsFresh`, `updateFresh`, `batchWriteChunked`. | Code audit |
| **Preserve `:batchWrite` (`e95f7937`)** | `purgeExpiredTrash` (`tool/push_daily.js:555-652`) already uses Firestore `:batchWrite`. Do not switch to `:commit` (aborts whole batch on one `FAILED_PRECONDITION`). | Code audit |
| **Quotas & Privacy** | Spark `50,000` reads/day; Workers Free `50` subrequests/invocation (`45`-subrequest Cron 4 ledger) & `1,000` KV writes/day; `firestore.rules` `< 1,000` expressions & `<= 10` doc accesses (`ADR-099`); `main.dart.js` gzip `-9 <= 1,162,000 B` & `0` deferred leaks; Sentry privacy (`ADR-034`); synchronous docs (`ADR-035`). | Project standing rules |

---

## 1. The Problem, Goals, Non-Goals & Critical User Journeys

### The Problem
After Phase 23 shipped admin auth, session, draft, and rules hardening (`#533`–`#539`), `origin/main` (`e4e2f603`) still exposes concrete production defects across four areas:
1. **Public data leaks and unsafe asset/updater paths:** Shared public streams (`priestsProvider`, `saintsProvider`, `alertsProvider`), `newsArchivePage`, and `sitemap.xml` omit draft/test/placeholder filtering; Android updater bypasses manifest/URL/zero-size checks; `389,982 B` of unreferenced `church-*.webp` assets remain bundled.
2. **Data loss, concurrency races, and booking lockout drift:** Creating a new season can hard-delete existing seasonal liturgies; wedding lockouts are ignored outside `/contact` and skip future fasting seasons; revision builder misses `U+001F`-encoded donation blocks; draft restore wipes saved cover images; season workspace and secondary admin controls bypass freshness/atomicity checks; `AdminsScreen` risks UID overwrite and concurrent zero-owner lockout; trash restore runs child updates before parent restore and omits single-doc `donations` guard; `/donations` badge and 4 admin strings still emit Eastern Arabic digits.
3. **Firestore rules bypasses (`ADR-099`):** `contact_messages` ignores `settings/features.sections.contactForm` and `weddingBookingOff`, rejects condolence safety overrides on hidden legacy slots, and omits subtype checks; editors can alter non-block fields on donation-block pages or overwrite/delete donation/ref-less media; `validNotifyRow` allows `\x1f` injection; `priests.photoUrl` accepts non-HTTPS schemes; `entries`/`pages`/`alerts` skip `startsAt < endsAt`.
4. **Cloudflare Worker quota races, PII logs, and Cron 4 overflow:** Concurrent requests bypass `/assistant` and `/push-queue` quotas; `/assistant` prefetches body/KV pre-auth and races refresh cooldown; `worker_sentry.js` misses PII scrubbing; `firestore_rest.js` truncates at `pageSize = 100` and mishandles NDJSON/NaN/token keys; Cron 4 exceeds 50 subrequests; `assistant_grounding.js` drops `\u001f`/`\u001e` blocks and ignores wedding lockouts; Gemini overload fails immediately without bounded `1x` retry + fallback allowlist.

### Goals & Non-Goals
- **Goals:** Resolve all 28 canonical Phase 24 Stitch IDs (32 including subsumed duplicates) across 9 focused execution PRs (`<= ~400` non-test lines/PR) with zero live regressions, one rules auto-deploy (`PR-24.6`), one manual Worker deploy (`PR-24.7b`), and a re-baselined `docs/plans/ROADMAP.md` (`PR-24.8`).
- **Non-Goals:** Archived/deleted loops (`120` insights); Anonymous Firebase Auth on `/push-queue`; Durable Objects; extra Workers; Blaze MFA UI (`344a3c86`); `d4671d32` plugin registrant hack; `40d3e695` `seasonsProvider` on `/ask`; `contact_receipts/{id}` (Phase 25); `5b00c0f5` (Phase 27); Loop 17 devotional features (Phase 29); `/donations` payment account, copy, or seed changes.

### Critical User Journeys (CUJs)
1. **Public visitor browsing Priests, Saints, News, and Wedding Booking:** Given test/draft records exist in Firestore or an admin activates a future fasting season, when a visitor browses `/about`, `/news`, `/search`, `/ask`, `/public-services`, or `/contact`, then zero test/draft entries appear, `sitemap.xml` excludes them, wedding dates inside active or future fasts are blocked consistently across surfaces, and `/donations` displays Western digits (`0-9`).
2. **Admin editing Seasons, Drafts, Trash, and Admins:** Given an editor creates a new season, removes a seasonal liturgy, restores a draft after picking a pending cover image, restores a trashed category, or reorders pages containing a donation block, when actions execute (including concurrent edits by another admin), then existing liturgies are soft-deleted or detached (never hard-deleted), saved cover images survive restore, stale writes fail with `StaleDocumentException`, donation-block reorder (`order`, `updatedAt`, `updatedBy`) succeeds, and owners cannot concurrently lock out the last active owner.
3. **Firestore Rules & Cloudflare Worker Operations:** Given an unauthenticated caller or editor submits malformed/unauthorized writes or concurrent `/assistant` / `/push-queue` traffic, when rules or Workers evaluate the request, then unauthorized writes are rejected within `1,000` expressions / `<= 7` doc accesses on `contact_messages`, Cron 4 completes within `<= 45` subrequests, `worker_sentry.js` scrubs PII, and grounding decodes `\u001f`/`\u001e` custom-page blocks including donation details.

---

## 2. Directory Index

| File | Purpose |
| :--- | :--- |
| [PLAN.md](PLAN.md) | Baseline, locked decisions, CUJs, DAG, alternatives, NFRs, and rollback procedures |
| [STATUS.md](STATUS.md) | Owner gate checklist, execution tracker, and critical verification items |
| [HANDOFF.md](HANDOFF.md) | Worktree setup, merge order, Lane B deploy runbooks, verification commands, Loop Breaker |
| [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) | Symbol-first `git grep`, Phase 24 traps, lane boundaries, verification matrix |
| [concepts_brief.md](concepts_brief.md) | Locked EGM brainstorm brief with Goldfish review resolutions |
| [PR-24.1-public-leaks-updater-dead-assets.md](PR-24.1-public-leaks-updater-dead-assets.md) | Wave 1, Lane A: `b66562a0` (+`30be3bf9`), `4fee59d6`, `d5fbafc4` |
| [PR-24.2-seasons-safety-wedding-lockouts.md](PR-24.2-seasons-safety-wedding-lockouts.md) | Wave 1, Lane A: `d2087574`, `15dbbb4e` (client), `70571845` (`+f8fea6a9`) |
| [PR-24.3-admin-revisions-drafts-season-atomicity.md](PR-24.3-admin-revisions-drafts-season-atomicity.md) | Wave 1, Lane A: `3d7ee988`, `7a256c36`, `f4371fd7` (MUST merge before `PR-24.6`) |
| [PR-24.4-admin-concurrency-lockout-restore.md](PR-24.4-admin-concurrency-lockout-restore.md) | Wave 2, Lane A: `c142d541`, `033bbdc9`, `208600e5` |
| [PR-24.5-donations-numerals-trash-guard.md](PR-24.5-donations-numerals-trash-guard.md) | Wave 2, Lane B: `6a48eb72`, `c6a54506` (owner-approved defensive `/donations`) |
| [PR-24.6-firestore-rules-hardening-batch.md](PR-24.6-firestore-rules-hardening-batch.md) | Wave 3, Lane B: consolidated `firestore.rules` batch (auto-deploys on merge) |
| [PR-24.7a-worker-quota-auth-cooldown-sentry.md](PR-24.7a-worker-quota-auth-cooldown-sentry.md) | Wave 4, Lane B: quota races, pre-auth JWKS-only, cooldown lock, Sentry PII |
| [PR-24.7b-worker-pagination-cron4-grounding-retry.md](PR-24.7b-worker-pagination-cron4-grounding-retry.md) | Wave 4, Lane B: pagination, Cron 4 ledger, `\u001f`/`\u001e` + wedding parity, `1x` retry + single deploy |
| [../ROADMAP.md](../ROADMAP.md) | Re-baselined master roadmap (Phases 24–29) and 184-ID traceability matrix |

---

## 3. Dependency DAG & PR Stack

```mermaid
flowchart LR
  P8["PR-24.8 (Wave 0, Docs)<br/>Plan Packet & ROADMAP"]
  P1["PR-24.1 (Wave 1, Lane A)<br/>Public Leaks, Updater & Assets"]
  P2["PR-24.2 (Wave 1, Lane A)<br/>Seasons Safety & Wedding Lockout"]
  P3["PR-24.3 (Wave 1, Lane A)<br/>Revisions, Drafts & Atomicity"]
  P4["PR-24.4 (Wave 2, Lane A)<br/>Concurrency, Lockout & Restore"]
  P5["PR-24.5 (Wave 2, Lane B)<br/>Donations Numerals & Trash Guard"]
  P6["PR-24.6 (Wave 3, Lane B)<br/>firestore.rules (auto-deploy)"]
  P7A["PR-24.7a (Wave 4, Lane B)<br/>Worker Quota, Auth & Sentry"]
  P7B["PR-24.7b (Wave 4, Lane B)<br/>Pagination, Cron 4 & Grounding"]
  WDEP["Owner: single<br/>npx wrangler deploy"]

  P8 -.-> P1
  P2 --> P3 --> P6
  P4 --> P5
  P7A --> P7B --> WDEP
```

| PR | Wave | Lane | Branch | Est. Non-Test Lines | Bundle Delta | Net Reads/Day | Depends On | Gate |
| :--- | :--- | :--- | :--- | ---: | :--- | :--- | :--- | :--- |
| `PR-24.8` | Wave 0 | Docs | `docs/phase24-plan` | docs | `0 B` | `0` | — | Link + 184-ID + EGM lint |
| `PR-24.1` | Wave 1 | Lane A | `fix/p24-1-public-leaks-updater-assets` | ~105L | `-389,982 B` static (`0 B` JS) | `0` | — | CI + CodeScene |
| `PR-24.2` | Wave 1 | Lane A | `fix/p24-2-seasons-safety-wedding-lockouts` | ~115L | `0 B` | `0` | — | CI + CodeScene |
| `PR-24.3` | Wave 1 | Lane A | `fix/p24-3-admin-revisions-drafts-seasons` | ~120L | `0 B` | `0` | `PR-24.2` | CI + CodeScene |
| `PR-24.4` | Wave 2 | Lane A | `fix/p24-4-admin-concurrency-lockout-restore` | ~150L | `0 B` | `0` | — | CI + CodeScene |
| `PR-24.5` | Wave 2 | Lane B | `fix/p24-5-donations-numerals-trash-guard` | ~35L | `0 B` | `0` | `PR-24.4` | Owner OK (zero data edit) |
| `PR-24.6` | Wave 3 | Lane B | `fix/p24-6-firestore-rules-hardening` | ~85L | `0 B` | `+0` (`<= 7/10` batch) | **`PR-24.3`** | Owner OK + `< 1,000` exprs + auto-deploy |
| `PR-24.7a` | Wave 4 | Lane B | `fix/p24-7a-worker-quota-auth-sentry` | ~210L | `0 B` | Workers Free | — | Owner OK + `node --test` |
| `PR-24.7b` | Wave 4 | Lane B | `fix/p24-7b-worker-pagination-cron4-grounding` | ~255L | `0 B` | `<= 45` subreqs | `PR-24.7a` | Owner OK + single `npx wrangler deploy` |

---

## 4. Global Gates, Alternatives Considered & Non-Functional Requirements

### Global Gates
- **Web Bundle Ceiling:** `flutter build web --release --source-maps && node tool/check_web_bundle.mjs build/web` remains `<= 1,162,000 B` gzip `-9` with `0` deferred leaks.
- **Rules Budget (`PR-24.6`, `ADR-099`):** `(cd tool/rules_test && npm test)` passes 100%, including worst-case `contact_messages` batch (`<= 7` accesses), donation-block page reorder/edit, legacy `refs: null` non-donation media, `validNotifyRow` `\x1f`, `priests.photoUrl`, and `validDateOrder`.
- **Worker Free-Tier Gate (`PR-24.7a` / `PR-24.7b`):** `node --test web/*.test.mjs tool/*.test.mjs tool/perf/*.test.mjs` passes 100%; Cron 4 stays `<= 45` subrequests; daily KV writes stay `< 1,000`.
- **CodeScene & SonarCloud:** Run `code_health_review`, `code_health_score`, and `pre_commit_code_health_safeguard` on every changed file before push; duplication `<= 3%`.
- **Synchronous Docs (`ADR-035`):** Each implementation PR updates its listed `docs/memory-bank/` files (ADR assigned at merge in `10-decisions-and-history.md`), Arabic `documentation/` files, and [STATUS.md](STATUS.md).

### Alternatives Considered
- **Anonymous Firebase Auth on `POST /push-queue` (`3127fa3c` Sol. A):** Rejected by author: leaks `firebase-auth.js` into public web boot, risks `/admin` session collision, bypasses `/assistant` per-device quota, causes cached-PWA `401` loops, and forces two Worker deploys.
- **Full 38-item / 14–15 PR Phase 24:** Rejected by author: delays P0/P1 data-loss and security fixes behind P2/perf/polish items.
- **Block all non-owner mutations on donation-block pages (`6c43f2c1`):** Rejected after code audit: breaks `AdminRepository.reorder`, which writes `['order', 'updatedAt', 'updatedBy']`. Narrowed to allow `changed.hasOnly(['order', 'updatedAt', 'updatedBy'])`.
- **Replace `:batchWrite` with `:commit` in `purgeExpiredTrash` (`e95f7937`):** Rejected after code audit: `tool/push_daily.js:555-652` already uses `:batchWrite`, and `:commit` aborts the entire batch on a single `FAILED_PRECONDITION`.
- **Bundle `contact_receipts/{id}` (`334ae13c`/`68cd44a7`) in `PR-24.6`:** Deferred to Phase 25: extra Spark read/write cost, no `purgeExpiredTrash` support, and additional rules budget pressure.
- **Patch `web_plugin_registrant.dart` (`d4671d32`):** Rejected: all 4 `package:http` callers are already deferred out of `main.dart.js`; patching plugin registration breaks standard `flutter build web`.
- **Durable Objects (`eb82b92c` Sol. B) / New Identity Toolkit Worker (`8ab90baa` Sol. B) / Blaze MFA (`344a3c86`):** Rejected by author: violates Spark Free / Workers Free limits.
- **Re-add `seasonsProvider` to `/ask` (`40d3e695`):** Rejected by author: regresses `#518` stream isolation.

### Non-Functional Requirements & Rollback
- **Security & Privacy:** All Worker Sentry payloads scrubbed to `ADR-034` parity (`tool/worker_sentry.test.mjs`). No secrets in code, logs, or PR bodies.
- **Rollback — `PR-24.6` (`firestore.rules`):** Open hotfix branch with `git revert <merge-sha>`, squash-merge (auto-redeploys via `deploy.yml` `deploy-rules`), or run emergency owner command `firebase deploy --only firestore:rules --project asafra-church-portal --non-interactive` from pre-merge SHA.
- **Rollback — `PR-24.7a` / `PR-24.7b` (Cloudflare Worker):** Owner runs `npx wrangler rollback` to revert live Worker traffic immediately, then reverts the PR on `main` and redeploys cleanly after fix.
