# دليل التسليم وسير العمل (Phase 12 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** لـ `PR-12.3` و`PR-12.4` اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). شغّل Stitch على insights تلك الحزمة فقط. إن رُفعت loop إلى `CREATE_ASSETS`، أرجعها إلى `CREATE_SUGGESTIONS` فور فتح الـ PR وأغلق أي PR خارج النطاق. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات، والتقط لقطات UI إن تغيّرت الواجهة. الدمج للمالك فقط وبعد كل البوابات. ثم الحزمة التالية.

- **Protected branch:** `main` — always branch from `origin/main` in a clean worktree (`git worktree add -b <branch> ..\church-portal-<tag> origin/main`).
- **Verification:** Run `flutter analyze`, `NO_PROXY=127.0.0.1,localhost flutter test`, `node --test web/*.test.mjs tool/*.test.mjs tool/perf/*.test.mjs`, `flutter build web --release --source-maps`, `python3 tool/fingerprint_web_bundle.py build/web`, `python3 tool/fingerprint_icon_fonts.py build/web`, `node tool/check_web_bundle.mjs build/web`.
- **CodeScene:** Run `code_health_review`, `code_health_score`, and `pre_commit_code_health_safeguard` before every commit.
- **Worker Deploy:** ذكّر المالك بـ `npx wrangler deploy` بعد أقنعة الحذف في `PR-12.5` فقط. تصغير الصورة على أندرويد/IO وليس الويب. ابقَ تحت `DEFAULT_TRASH_MAX_SUBREQUESTS`.
- **Loop Breaker:** Stop after 2 consecutive failures on the same check and report to owner.
