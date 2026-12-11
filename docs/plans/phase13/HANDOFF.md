# دليل التسليم وسير العمل (Phase 13 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** لـ `PR-13.2` و`PR-13.3` و`PR-13.4b` و`PR-13.5` اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). شغّل Stitch على insights تلك الحزمة فقط. جزء القواعد في `2e7b0825` يبقى `PR-13.4a` (Lane B). إن رُفعت loop إلى `CREATE_ASSETS`، أرجعها إلى `CREATE_SUGGESTIONS` فور فتح الـ PR وأغلق أي PR خارج النطاق. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات، والتقط لقطات UI إن تغيّرت الواجهة. الدمج للمالك فقط وبعد كل البوابات. ثم الحزمة التالية.

- **Worktree:** Clean worktree from `origin/main` per PR; serial execution.
- **Rules-First (`PR-13.4a`):** Include accept/reject emulator tests; run `(cd tool/rules_test && npm test)`; wait for `deploy-rules` green on `main` before merging `PR-13.4b`.
- **Android (`PR-13.6`):** Never change `APK_HOST`, `applicationId`, or signing configs.
- **Verification & CodeScene:** Full `flutter analyze`, `flutter test`, `check_web_bundle.mjs`, and `pre_commit_code_health_safeguard`.
