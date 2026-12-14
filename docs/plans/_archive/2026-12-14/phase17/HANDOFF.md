# دليل التسليم وسير العمل (Phase 17 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A — Start Stitch → Review after Stitch:** لـ `PR-17.5a` و`PR-17.5b` اتبع [التسلسل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) وأوامر [Stitch Start](PLAN.md#stitch-start). الحلقة `_eSKWCDvnOg` تحمل أيضًا `PR-17.4` (Lane B، `pubspec.yaml`). لا ترفعها إلى `CREATE_ASSETS`؛ استخدم insights الحزمة فقط، وأرجعها فورًا إن رُفعت، وأغلق أي PR يمس `pubspec.yaml` أو workflows. طابق الملفات والمهام وسقف `1,162,000 B` والـ ADR عند الدمج، ثم `@coderabbitai review` و`@sentry review`، وانتظر CI + CodeScene + SonarCloud (`success` أو `skipped`)، وراجع الـ diff وكل تعليق وأصلح الحقيقي باختبارات. الدمج للمالك فقط وبعد كل البوابات. ثم الحزمة التالية.

- **Workflows (`PR-17.2`):** اربط `${{ vars.* }}` / `${{ inputs.* }}` عبر `env:` لا داخل `run:`. لا تضف نشر Worker (`PR-17.3` مُسقَط).
- **`PR-17.4`:** Lane B. أي حذف من `pubspec.yaml` يمر مع `tool/check_web_bundle.mjs`.
- **Dead Code (`PR-17.4`):** Verify zero callers via `git grep` before deleting any Dart or JS symbol.
- **Verification:** `flutter analyze`, `flutter test`, `node --test tool/*.test.mjs`, `(cd tool/rules_test && npm test)`, `check_web_bundle.mjs`, `pre_commit_code_health_safeguard`.
