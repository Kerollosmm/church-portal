# دليل التسليم وسير العمل (Phase 17 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Workflows (`PR-17.2`, `17.3`):** Always bind `${{ vars.* }}` / `${{ inputs.* }}` via `env:` blocks, never inline in `run:` scripts.
- **Dead Code (`PR-17.4`):** Verify zero callers via `git grep` before deleting any Dart or JS symbol.
- **Verification:** `flutter analyze`, `flutter test`, `node --test tool/*.test.mjs`, `(cd tool/rules_test && npm test)`, `check_web_bundle.mjs`, `pre_commit_code_health_safeguard`.
