# Phase 24 — Handoff Runbook

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md), and the single `PR-24.*.md` file assigned to your branch before editing code.
> **Two-Lane Mode:** Lane A (`PR-24.1`–`PR-24.4`) touches client/tests/docs only. Lane B (`PR-24.5` defensive `/donations` code, `PR-24.6` `firestore.rules`, `PR-24.7a`/`PR-24.7b` Cloudflare Worker) requires explicit owner approval.

---

## 1. Repository & Worktree Safety

- **Protected branch:** `main` — never commit or push directly to `main`.
- **Isolated worktrees (one checkout per agent, strictly off `origin/main`):**
  ```powershell
  git fetch origin
  git worktree add -b <branch> ..\church-portal-<tag> origin/main
  ```
- **Git hygiene:** Never force-push or rebase pushed branches. To catch up with `main`, run `git fetch origin; git merge origin/main`. Stage with explicit pathspecs.
- **Live data safety:** Never touch production Firestore, never run `seed_firestore.js --force`, never run `npx wrangler deploy` from an agent session, and never send test push notifications.
- **No secrets:** Never commit service-account JSON, private keys, tokens, or passwords.

---

## 2. Strict Merge Ordering & External Sync

1. **Client-before-client (file overlap):**
   - `PR-24.2` -> `PR-24.3` (shared `lib/ui/admin/doc_editor.dart:2512-2540`).
   - `PR-24.4` -> `PR-24.5` (shared `lib/ui/admin/collection_list.dart:3145-3247` `_restoreFromTrash`).
2. **Client-before-rules (runtime safety):**
   - `PR-24.3` -> `PR-24.6` (`3d7ee988` fixes `U+001F` donation block classification in `revisions.dart` before `6c43f2c1` enforces owner-only rules on donation-block pages).
3. **Worker split (single deploy):**
   - `PR-24.7a` -> `PR-24.7b` -> **one** manual owner `npx wrangler deploy`.
4. **External sync (non-blocking):**
   - Owner fast-forwards `dev` (`89d65e10` -> `e4e2f603`) and rebases PR `#540` (`156a035d`, `/readings` files only) separately.

---

## 3. Lane B Operational Runbook

### `PR-24.5` — Defensive `/donations` Polish & Guard
- Verify `git diff origin/main -- assets/seed/ tool/gen_seed.py firestore.rules` is completely empty.
- Confirm only Western numerals (`donations_page.dart`, 4 `admin_strings.dart` keys, `western_numerals_polish_test.dart`) and `_restoreFromTrash` single-doc `donations` guard changed.

### `PR-24.6` — `firestore.rules` Batch (Auto-Deployed on Merge)
- Do **not** mix unrelated UI edits into `PR-24.6`.
- Confirm `PR-24.3` is already merged into `main`.
- `.github/workflows/deploy.yml` runs `rules-test` and `deploy-rules` automatically after squash-merge to `main`.
- **Optional post-deploy hygiene:** Owner may run **Owner Orphan Sweep** in `/admin` to backfill `refs` on legacy `refs: null` media documents (`38e1a1ed` tolerates untouched legacy `refs: null` non-donation records, so sweep is not a hard blocker).
- **Rollback:** Revert `<merge-sha>` on a hotfix branch and squash-merge (auto-redeploy), or run manually from pre-merge SHA:
  ```powershell
  firebase deploy --only firestore:rules --project asafra-church-portal --non-interactive
  ```

### `PR-24.7a` & `PR-24.7b` — Cloudflare Worker Batch (Single Manual Deploy)
- Do **not** deploy between `PR-24.7a` and `PR-24.7b`.
- After both PRs squash-merge to `main` and CI is green, owner runs once from clean `main`:
  ```powershell
  npx wrangler deploy
  ```
- **Smoke check after deploy:** Verify next Cron 3 (`3 2,8,14,20 * * *`) and Cron 4 (`0 15,16 * * *`) invocations stay `<= 45` subrequests with zero `Too many subrequests` errors in Cloudflare dashboard logs, and verify `/ask` answers questions grounded in custom-page `\u001f`/`\u001e` blocks.
- **Rollback:** Run `npx wrangler rollback` immediately, then revert the offending PR on `main` and redeploy.

---

## 4. Standard Verification Commands

### Windows PowerShell 5.1 (local)
```powershell
flutter pub get
flutter analyze
$env:NO_PROXY="127.0.0.1,localhost"; flutter test
```

Rules emulator (`PR-24.6`; Java 11+ required):
```powershell
cd tool/rules_test; npm ci --no-audit --no-fund; npm test
```

Cloudflare Worker & JS unit tests (`PR-24.7a`, `PR-24.7b`):
```powershell
node --test web/*.test.mjs tool/*.test.mjs tool/perf/*.test.mjs
```

Web release build & bundle gate (all Dart/UI/asset PRs):
```powershell
flutter build web --release --source-maps
python3 tool/fingerprint_web_bundle.py build/web
python3 tool/fingerprint_icon_fonts.py build/web
node tool/check_web_bundle.mjs build/web
```

Seed check (only if seed scripts changed; Phase 24 makes zero seed edits):
```powershell
python3 tool/gen_seed.py
```

### Bash Equivalent (CI / Linux)
```bash
flutter analyze
NO_PROXY=127.0.0.1,localhost flutter test
(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)
node --test web/*.test.mjs tool/*.test.mjs tool/perf/*.test.mjs
flutter build web --release --source-maps && node tool/check_web_bundle.mjs build/web
```

**CodeScene MCP Gate:** Before committing/pushing any code PR, run `code_health_review` on changed files, confirm `code_health_score` (no drop on existing files; `10.0` on new files), and run `pre_commit_code_health_safeguard`. If unavailable, report as a blocker rather than marking passed.

---

## 5. Hark-Workflow Loop & Loop Breaker

1. Write `.work/<branch>/status.md` before editing code.
2. Implement test-first, pass the local gate above, update `docs/memory-bank/`, Arabic `documentation/`, and [STATUS.md](STATUS.md) in the same PR.
3. Open a draft PR targeting `main`, trigger `@coderabbitai review` and `@sentry review`, fix real findings with tests, resolve threads.
4. Wait for green CI on exact head SHA, squash-merge after required approvals, record assigned ADR in [STATUS.md](STATUS.md) and `docs/memory-bank/10-decisions-and-history.md`.
5. Verify Deploy workflow job by job and live HTTP 200 / bundle contents.

**Loop Breaker:** Stop and report to the owner instead of making a third blind try if:
- The same test, build, emulator test, or CI job fails **twice in a row** for the same reason.
- CodeScene reports a drop on a touched file or `< 10.0` on a new file.
- `check_web_bundle.mjs` reports any deferred leak or `main.dart.js` gzip `> 1,162,000 B`.
- Any `firestore.rules` emulator test hits the `1,000`-expression or `10`-access cap.
- Non-test diff exceeds `~400` lines (split before pushing).
