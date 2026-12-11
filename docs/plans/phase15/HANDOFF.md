# دليل التسليم وسير العمل (Phase 15 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Worker Tests:** Run `node --test tool/assistant_worker.test.mjs` alongside `flutter test`.
- **Rules Tests (`PR-15.4a`):** Run `(cd tool/rules_test && npm test)` and verify `editor` cannot modify owner-only keys on `settings/assistant`.
- **CodeScene & Bundle:** `check_web_bundle.mjs <= 1,162,000 B`, `0` deferred leaks, `pre_commit_code_health_safeguard` green.
