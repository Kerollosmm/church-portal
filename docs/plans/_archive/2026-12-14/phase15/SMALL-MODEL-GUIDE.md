# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 15)

1. Locate symbols via `git grep -n "<symbol>" <file>`.
2. **Privacy (ADR-034):** Never send user prompts/questions to Sentry.
3. **Schedule Parity (`PR-15.2`):** Reuse `resolveDayScheduleSnapshot` from `lib/domain/schedule_snapshot.dart` and `FeatureSettings.effectiveAt`.
4. **PR Size:** `<= ~400` non-test lines per PR.
