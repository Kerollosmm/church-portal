# حالة التنفيذ (Phase 12 Status Tracker)

> **Baseline:** After Phase 11 (ADR at that merge). Latest on `main`: `ADR-142`.
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-12.1`):** `beforeSend` و`errorReporting` يمران. التوفير يُقاس بـ gzip `-9` لا Brotli. رموز Sentry تُرفع ولا تُنشر الخرائط بـ `no-cache`.
- [ ] **Gate 2 (`PR-12.5`):** المالك يشغّل `npx wrangler deploy` لأقنعة الحذف فقط. العزل لأندرويد/IO لا للويب.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-12.1` | Lane B | `perf/defer-sentry-and-bundle-leaks` | Planned | at merge | `>= baseline` | gzip `-9` drop, measure | `2a75dde2`, `6059fa19`, `c13e25dc` |
| `PR-12.2` | Lane B | `perf/line-break-scanner-and-boot` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `543d86a1`, `e78e2375` Spark, `c1077aca` |
| `PR-12.3` | Lane A | `perf/scoped-clock-and-schedule-index` | Planned | at merge | `10.0` on new | `<= 1,162,000 B` | `2b3b4fff`, `3097baae` |
| `PR-12.4` | Lane A | `perf/search-index-quota-and-history` | Planned | at merge | `10.0` on new | `<= 1,162,000 B` | `dd0211db`, `a9b5a96c`, `b39b93ea`; Spark reads |
| `PR-12.5` | Lane B | `perf/media-sweep-isolate-and-trash` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | isolate = IO only; trash subrequests |
