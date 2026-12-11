# دليل التسليم وسير العمل (Phase 13 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Worktree:** Clean worktree from `origin/main` per PR; serial execution.
- **Rules-First (`PR-13.4a`):** Include accept/reject emulator tests; run `(cd tool/rules_test && npm test)`; wait for `deploy-rules` green on `main` before merging `PR-13.4b`.
- **Android (`PR-13.6`):** Never change `APK_HOST`, `applicationId`, or signing configs.
- **Verification & CodeScene:** Full `flutter analyze`, `flutter test`, `check_web_bundle.mjs`, and `pre_commit_code_health_safeguard`.
