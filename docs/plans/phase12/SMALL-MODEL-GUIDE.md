# دليل التنفيذ لنموذج أصغر (Small-Model Guide — Phase 12)

1. Locate symbols with `git grep -n "<symbol>" <file>` before reading.
2. **ADR-034 (Sentry):** Never drop `beforeSend` privacy scrubbing or `settings/features.errorReporting` toggle when deferring `sentry_flutter`.
3. **Web Bundle:** Confirm `0` deferred leaks in `check_web_bundle.mjs`.
4. **Pure Dart:** `SearchIndex` and `ScheduleIndex` belong in `lib/domain/` with unit tests and CodeScene `10.0`.
5. **PR Size:** Keep non-test lines `<= ~400` per PR; stop at "ready for review".
