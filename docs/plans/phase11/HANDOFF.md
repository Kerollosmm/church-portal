# دليل التسليم وسير العمل (Phase 11 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md), and the active `PR-*.md` file before starting.
> **Two-Lane Mode:** `PR-11.1`, `11.2`, `11.4` can be opened by Stitch Loop (`CREATE_ASSETS`) and reviewed via `stitch-loop-pr-review`. `PR-11.3` and `PR-11.5` run locally via `flash` subagents.

---

## 1. قواعد المستودع والفروع (Repo & Worktree Safety)

- **Protected branch:** `main` — never commit or push directly to `main`.
- **Clean worktrees:**
  ```powershell
  git fetch origin
  git worktree add -b <branch> ..\church-portal-<tag> origin/main
  ```
- **Git hygiene:** Never force-push or rebase pushed branches. Stage with explicit pathspecs (`git add <file1> <file2>`).
- **Live data safety:** Never touch production Firestore, never run `seed_firestore.js --force`, never send test pushes.

---

## 2. بوابة Cloudflare Worker (`PR-11.3`)

- `tool/push_queue.js`, `tool/push_sender.js`, `tool/push_daily.js`, `tool/push_reminders.js`, `tool/firestore_rest.js` deploy **only** via manual `npx wrangler deploy` by the owner.
- Remind the owner to run `npx wrangler deploy` immediately after `PR-11.3` merges to `main`.

---

## 3. أوامر التحقق القياسية (Standard Verification Commands)

```bash
flutter pub get
dart run tool/gen_cairo_tz.dart --check
flutter analyze
NO_PROXY=127.0.0.1,localhost flutter test
node --test tool/*.test.mjs
(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)
flutter build web --release --source-maps
python3 tool/fingerprint_web_bundle.py build/web
python3 tool/fingerprint_icon_fonts.py build/web
node tool/check_web_bundle.mjs build/web
```

**CodeScene MCP Gate:** Run `codescene:code_health_review`, `codescene:code_health_score`, and `codescene:pre_commit_code_health_safeguard` before every commit/push.

---

## 4. كاسر الحلقة (Loop Breaker)

Stop and report to the owner instead of guessing if:
- The same test, build, or CI job fails **twice in a row** for the same reason.
- CodeScene reports a score drop on a touched file or `< 10.0` on a new file.
- `node tool/check_web_bundle.mjs build/web` reports any deferred leak or gzip `> 1,162,000 B`.
- Changed non-test lines would exceed `~400` lines.
