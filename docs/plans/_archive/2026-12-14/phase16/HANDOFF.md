# دليل التسليم وسير العمل (Phase 16 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Lane A Execution:** All 5 PRs are Lane A. Start each one from its [Stitch Start](PLAN.md#stitch-start) block, then follow [Start Stitch → Review after Stitch](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review): insight-scoped `generate solutions`, reset any `CREATE_ASSETS` loop to `CREATE_SUGGESTIONS` when that PR opens, close out-of-scope PRs, match the packet (files, tasks, `1,162,000 B`, ADR at merge), `@coderabbitai review` and `@sentry review`, wait for CI + CodeScene + SonarCloud (`success` or `skipped`), review the diff and every bot comment, fix real issues with tests, capture UI screenshots when the UI changes, and leave merge to the owner.
- **Verification:** `flutter analyze`, `NO_PROXY=127.0.0.1,localhost flutter test`, `check_web_bundle.mjs`, `pre_commit_code_health_safeguard`.
