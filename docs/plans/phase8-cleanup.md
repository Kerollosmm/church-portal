# Phase 8 Code Health Cleanup Log

Post-launch maintainability items surfaced by CodeScene MCP on pre-existing code touched during late Phase 7 PRs (logged rather than refactored out-of-scope before launch):

| File | Score | Issue | Source PR |
|---|---|---|---|
| `test/assistant_test.dart` | `7.78` | 17 pre-existing large assertion blocks across prompt/conversation tests (threshold = 4) | `PR 7D-2` (`fix/p7d2-assistant-resilience`) |
| `test/error_reporting_test.dart` | `8.81` | Pre-existing yellow Code Health from large assertion/setup helpers | `PR 7D-2` (`fix/p7d2-assistant-resilience`) |
| `lib/domain/error_privacy.dart` | `7.46` | Pre-existing `scrubEventJson` (`cc = 32`, `LoC = 71`, `bumps = 4`, nesting depth = 4) and primitive/string-heavy args | `PR 7D-2` (`fix/p7d2-assistant-resilience`) |
