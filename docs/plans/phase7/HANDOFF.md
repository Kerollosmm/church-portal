# دليل التسليم وسير العمل (Phase 7 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md), and the active `PR-7*` file before starting.

---

## 0. قوائم التحقق للمالك (Owner Live Checklists — Owner Only, Never Run by Agent)

> **CRITICAL:** Agents must **never** modify GitHub repo variables, live Firestore `settings/features`, `/app/android/version.json`, or production Worker deploys. Run these steps yourself in order.

### Checklist A — `PR 7.1` Live Gate (MUST complete BEFORE `PR 7.2` merges)

1. **GitHub Actions variable:** In Repo → Settings → Secrets and variables → Actions → Variables, set `APK_MIN_SUPPORTED_BUILD` = `8` (leave `APK_HOST` unset).
2. **Republish `/app/android/version.json` with `"minSupportedBuild": 8`** (without rebuilding APKs or touching `applicationId`/signing), using `tool/patch_manifest_min_build.mjs` (added in `PR 7.1`) + `tool/publish_hosting_file.js`, then verify live:
   ```bash
   curl -sSf https://maximos-domadios-church.web.app/app/android/version.json | python3 -m json.tool
   # Assert: version == "1.0.7", build == 8, minSupportedBuild == 8, valid certSha256
   curl -sI https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm64.apk | head -n 5
   curl -sI https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm32.apk | head -n 5
   ```
3. **Update `/admin → متقدم` in live Firestore (`settings/features`):**
   - `installPrompt` = `true`
   - `installApkVersion` = `"1.0.7"`
   - `installAndroidUrl` = `https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm64.apk`
   - `installAndroidUrl32` = `https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.0.7/church-portal-arm32.apk`
   - **Last:** `installApkBuild` = `8`
4. **Verify live `settings/features` (read-only REST GET):**
   ```bash
   curl -sSf "https://firestore.googleapis.com/v1/projects/asafra-church-portal/databases/(default)/documents/settings/features" | python3 -c "import json,sys; f=json.load(sys.stdin)['fields']; print({k:f.get(k) for k in ('installPrompt','installApkBuild','installApkVersion','installAndroidUrl','installAndroidUrl32')})"
   ```
5. Confirm in `STATUS.md` / chat so `PR 7.2` may merge.

### Checklist B — `PR 7.2` Live REST 403 Check (immediately after `PR 7.2` deploys)

1. **Unauthenticated `GET` on a known hidden (`visible: false`) doc must return HTTP `403 PERMISSION_DENIED`:**
   ```bash
   curl -i "https://firestore.googleapis.com/v1/projects/asafra-church-portal/databases/(default)/documents/priests/<hiddenDocId>"
   ```
2. **Unauthenticated unfiltered `runQuery` must return HTTP `403 PERMISSION_DENIED`:**
   ```bash
   curl -i -X POST "https://firestore.googleapis.com/v1/projects/asafra-church-portal/databases/(default)/documents:runQuery" \
     -H "Content-Type: application/json" \
     -d '{"structuredQuery":{"from":[{"collectionId":"liturgies"}]}}'
   ```
3. **Unauthenticated filtered `runQuery` (`visible == true` AND `deletedAt == null`) must return HTTP `200`:**
   ```bash
   curl -i -X POST "https://firestore.googleapis.com/v1/projects/asafra-church-portal/databases/(default)/documents:runQuery" \
     -H "Content-Type: application/json" \
     -d '{"structuredQuery":{"from":[{"collectionId":"liturgies"}],"where":{"compositeFilter":{"op":"AND","filters":[{"fieldFilter":{"field":{"fieldPath":"visible"},"op":"EQUAL","value":{"booleanValue":true}}},{"fieldFilter":{"field":{"fieldPath":"deletedAt"},"op":"IS_NULL"}}]}},"limit":1}}'
   ```

### Checklist C — Pre-Launch Admin Cleanup & Worker Ops (no code)

- [ ] Remove or hide live test priests (`A test 2026-11-30`, `A test 20261130`, hidden `كاهن اختبار PR-83`).
- [ ] Delete the two offensive announcements sent on 14 Nov 2026.
- [ ] Remove editorial note `(لم يُؤكَّد أنه تابع للكنيسة)` from «كورال نغمات داود» on `/church-activities`.
- [ ] Disable or delete the leftover test editor account.
- [ ] Decide on / restore soft-deleted season «نهضة القديسين مكسيموس ودوماديوس» (21–25 Jan 2027, 30-day trash window from 1 Dec 2026 02:54 Cairo).
- [ ] Confirm Cloudflare Worker was deployed after PR `#202` (`npx wrangler deployments list`) so Cron 4 (`0 16 * * *`, `purgeExpiredTrash`) is active.

---

## 1. قواعد المستودع والفروع (Repo & Worktree Safety)

- **Protected branch:** `main` — **never** commit or push directly to `main`.
- **Clean worktrees:** Always create a fresh `git worktree` from `origin/main`, strictly one PR open at a time in order:
  `7.1 → [Checklist A] → 7.2 → [Checklist B] → 7.3 → 7.4 → 7.5 → [Part A Exit Gate] → 7A → 7B → 7C → 7D-1 → 7D-2 → 7E`
  ```bash
  git fetch origin
  git worktree add ../church-portal-<tag> -b <branch> origin/main
  ```
- **Git hygiene:** Never run `git push --force`, `git push --force-with-lease`, or `git rebase` on a pushed branch (`git fetch origin && git merge origin/main` instead). Stage only explicit pathspecs (`git add <file1> <file2>`), never `git add -A`.
- **Live data & Spark safety:** Never run `seed_firestore.js` without `--dry-run`, never trigger Worker crons manually during testing, and delete any «تجربة» preview Firestore docs immediately after testing.

---

## 2. أوامر التحقق القياسية (Standard Verification Commands)

Run inside the PR worktree:

```bash
flutter pub get
NO_PROXY=127.0.0.1,localhost flutter analyze
NO_PROXY=127.0.0.1,localhost flutter test --no-pub
dart run tool/gen_cairo_tz.dart --check
node --test web/*.test.mjs tool/*.test.mjs
(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)   # when firestore.rules or rules tests change (Java 11+)
python3 tool/gen_seed.py && git diff --exit-code -- assets/seed/seed.json tool/retired_seed_ids.json tool/known_seed_ids.json
flutter build web --release --source-maps
python3 tool/fingerprint_icon_fonts.py build/web
python3 tool/fingerprint_web_bundle.py build/web
node tool/check_web_bundle.mjs build/web
```

---

## 3. دورة كل PR (PR Lifecycle)

1. **Branch:** Create clean worktree from `origin/main` after the previous PR has been squash-merged (and any required Owner Checklist is confirmed).
2. **Status Note:** Initialize `.work/<branch>/status.md` before editing code.
3. **Implement (TDD):** Follow the tasks and Review Focus in `PR-7*`, locating targets by **symbol name** (`git grep`).
4. **Verify locally:** Run the Standard Verification Commands above (`<= 1,399,000 B` gzip `-9`, `0` deferred leaks).
5. **Sync docs in same PR:** Update relevant `docs/memory-bank/` files (use `next available ADR` in drafts; record actual `ADR-XXX` in `10-decisions-and-history.md` and `STATUS.md` upon merge), Arabic `documentation/` when public/admin/ops behavior changes, and tick [STATUS.md](STATUS.md).
6. **Open Draft PR → Review Loop:** Push branch, open draft PR with exact test counts and `main.<hash>.dart.js` gzip size, mark ready once CI is green, request `@coderabbitai review` and `@sentry review`, fix real findings, reply & resolve every thread.
7. **Merge & Deploy Verify:** Confirm Linux CI green on head SHA, squash-merge **only when the owner says so** (never `--admin`), verify `Deploy to Firebase` on merge SHA, live HTTP 200, and bundle checks. Clean up worktree (`git worktree remove ../church-portal-<tag>`).

---

## 4. كاسر الحلقة (Loop Breaker)

Stop and report to the owner instead of guessing if:
- The same test, build, or CI job fails **twice in a row** for the same reason.
- `node tool/check_web_bundle.mjs build/web` reports any deferred-module leak, forbidden main-bundle source, or gzip > `1,399,000 B`.
- `tool/rules_test` fails on Firestore's 1,000-expression limit or static `list` planner.
- Any protected area («المشرفون», «التبرعات», «مبنى الكنيسة الجديد», App Check enforcement, `APK_HOST`, `applicationId`, signing) would need modification.
