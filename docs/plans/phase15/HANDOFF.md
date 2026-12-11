# دليل التسليم وسير العمل (Phase 15 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Worker Tests:** Run `node --test tool/assistant_worker.test.mjs` alongside `flutter test`.
- **Rules Tests (`PR-15.4a`):** `(cd tool/rules_test && npm test)`. المفاتيح الحقيقية في `validAssistant` وليس `quota` / `allowedDomains`. الكتابة اليوم `isOwner()` على المستند كله.
- **CodeScene & Bundle:** `check_web_bundle.mjs <= 1,162,000 B`, `0` deferred leaks, `pre_commit_code_health_safeguard` green.
