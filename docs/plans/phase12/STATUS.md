# حالة التنفيذ (Phase 12 Status Tracker)

> **Baseline:** After Phase 11 (`ADR-147`).
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-12.1`):** Verify Sentry `beforeSend` & `errorReporting` toggle tests pass; verify `check_web_bundle.mjs` gzip reduction.
- [ ] **Gate 2 (`PR-12.5`):** Owner runs `npx wrangler deploy` for `45ce5b36` trash purge field masks.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | Reserved ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-12.1` | Lane B | `perf/defer-sentry-and-bundle-leaks` | Planned | `ADR-148` | `>= baseline` | Drops ~40+ KB | `2a75dde2` (+ `b64617e6`, `63e79402`) |
| `PR-12.2` | Lane B | `perf/line-break-scanner-and-boot` | Planned | `ADR-149` | `>= baseline` | `<= 1,162,000 B` | `1ee68829`, `83687dee`, `543d86a1` |
| `PR-12.3` | Lane A | `perf/scoped-clock-and-schedule-index` | Planned | `ADR-150` | `10.0` on new | `<= 1,162,000 B` | `2b3b4fff`, `3097baae` |
| `PR-12.4` | Lane A | `perf/search-index-quota-and-history` | Planned | `ADR-151` | `10.0` on new | `<= 1,162,000 B` | `dd0211db`, `22712d90`, `a9b5a96c` |
| `PR-12.5` | Lane B | `perf/media-sweep-isolate-and-trash` | Planned | `ADR-152` | `>= baseline` | `<= 1,162,000 B` | `bb55c37d`, `766ca013`, `45ce5b36` |
