# دليل التسليم وسير العمل (Phase 14 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Worktree:** Clean worktree from `origin/main` per PR; serial execution.
- **Documentation (ADR-035):** Update `documentation/` (Arabic) with real admin labels from `admin_page.dart`, `admin_schema.dart`, and `l10n.dart`.
- **Verification & CodeScene:** `flutter analyze`, `flutter test`, `check_web_bundle.mjs`, and `pre_commit_code_health_safeguard`.
