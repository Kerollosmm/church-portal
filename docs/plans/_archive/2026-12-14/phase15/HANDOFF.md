# دليل التسليم وسير العمل (Phase 15 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** لـ `PR-15.2` و`PR-15.4b` اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). شغّل Stitch على insights تلك الحزمة فقط. قواعد `PR-15.4a` تبقى Lane B؛ أغلق أي PR يمس `firestore.rules`. إن رُفعت loop إلى `CREATE_ASSETS`، أرجعها إلى `CREATE_SUGGESTIONS` فور فتح الـ PR وأغلق أي PR خارج النطاق. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات، والتقط لقطات UI إن تغيّرت الواجهة. الدمج للمالك فقط وبعد كل البوابات. ثم الحزمة التالية.

- **Worker Tests:** Run `node --test tool/assistant_worker.test.mjs` alongside `flutter test`.
- **Rules Tests (`PR-15.4a`):** `(cd tool/rules_test && npm test)`. المفاتيح الحقيقية في `validAssistant` وليس `quota` / `allowedDomains`. الكتابة اليوم `isOwner()` على المستند كله.
- **CodeScene & Bundle:** `check_web_bundle.mjs <= 1,162,000 B`, `0` deferred leaks, `pre_commit_code_health_safeguard` green.
