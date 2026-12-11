# دليل التسليم وسير العمل (Phase 12 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Protected branch:** `main` — always branch from `origin/main` in a clean worktree (`git worktree add -b <branch> ..\church-portal-<tag> origin/main`).
- **Verification:** Run `flutter analyze`, `NO_PROXY=127.0.0.1,localhost flutter test`, `node --test web/*.test.mjs tool/*.test.mjs tool/perf/*.test.mjs`, `flutter build web --release --source-maps`, `python3 tool/fingerprint_web_bundle.py build/web`, `python3 tool/fingerprint_icon_fonts.py build/web`, `node tool/check_web_bundle.mjs build/web`.
- **CodeScene:** Run `code_health_review`, `code_health_score`, and `pre_commit_code_health_safeguard` before every commit.
- **Worker Deploy:** ذكّر المالك بـ `npx wrangler deploy` بعد أقنعة الحذف في `PR-12.5` فقط. تصغير الصورة على أندرويد/IO وليس الويب. ابقَ تحت `DEFAULT_TRASH_MAX_SUBREQUESTS`.
- **Loop Breaker:** Stop after 2 consecutive failures on the same check and report to owner.
