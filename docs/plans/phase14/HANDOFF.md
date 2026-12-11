# دليل التسليم وسير العمل (Phase 14 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** لـ `PR-14.2` حتى `PR-14.6` اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). شغّل Stitch على insights تلك الحزمة فقط. `PR-14.1` مسار ب. إن رُفعت loop إلى `CREATE_ASSETS`، أرجعها إلى `CREATE_SUGGESTIONS` فور فتح الـ PR وأغلق أي PR خارج النطاق. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات، والتقط لقطات UI إن تغيّرت الواجهة. الدمج للمالك فقط وبعد كل البوابات. ثم الحزمة التالية.

- **Worktree:** Clean worktree from `origin/main` per PR; serial execution.
- **Documentation (ADR-035):** Update `documentation/` (Arabic) with real admin labels from `admin_page.dart`, `admin_schema.dart`, and `l10n.dart`.
- **Verification & CodeScene:** `flutter analyze`, `flutter test`, `check_web_bundle.mjs`, and `pre_commit_code_health_safeguard`.
