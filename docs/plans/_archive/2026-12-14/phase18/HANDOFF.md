# دليل التسليم وسير العمل (Phase 18 Handoff Runbook — Optional)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** بعد موافقة المالك على الحزمة، اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). `PR-18.1` هو جزء الواجهة. `PR-18.2` و`PR-18.3` يبقيان قواعد/CSP في مسار ب: Stitch لا يمس `firestore.rules` ولا CSP، وأي PR يفعل ذلك يُغلق ويُفصَل. شغّل insights تلك الحزمة فقط على `mViKaBUU1Uo`، وأرجع الحلقة إلى `CREATE_SUGGESTIONS` فور الفتح. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات، والتقط لقطات UI. الدمج للمالك فقط وبعد كل البوابات.

- **Owner Go/No-Go:** Do not open any Phase 18 branch without explicit owner approval.
- **Deferred & CSP:** Verify `0` deferred leaks in `check_web_bundle.mjs` and test CSP `frame-src` for YouTube privacy-enhanced (`youtube-nocookie.com`) / SoundCloud / Drive embeds.
- **Rules-First:** Split `firestore.rules` changes into rules-only PRs and wait for `deploy-rules` green on `main`.
