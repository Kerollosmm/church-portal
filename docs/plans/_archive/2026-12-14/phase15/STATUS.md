# حالة التنفيذ (Phase 15 Status Tracker)

> **Baseline:** After Phase 14 (ADR at that merge). Latest on `main`: `ADR-142`.
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-15.1`, `15.3`):** Owner runs `npx wrangler deploy` after Worker changes merge.
- [ ] **Gate 2 (`PR-15.4a`):** Owner OK + `@coderabbitai full review` + `deploy-rules` green before `PR-15.4b`.
- [ ] **Gate 3 (`PR-15.1`, `15.4b`):** Owner reviews `320 px` / `400 px` / `1400 px` RTL/LTR screenshots.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-15.1` | Lane B | `feat/assistant-recovery-quota-and-persist` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `dd5467f3` R1 (+ `719b0610`), `6a1929c5` |
| `PR-15.2` | Lane A | `feat/assistant-liturgical-and-schedule-parity` | Planned | `at merge` | `>= baseline` | `<= 1,162,000 B` | `794254dc`, `5041573c`, `a5cba28a`, `d19d81ef` |
| `PR-15.3` | Lane B | `feat/assistant-worker-grounding-and-kv` | Planned | at merge | `>= baseline` | `0 B` Dart delta | `924444e9`, `f6191b7a` KV, `aa91636b` |
| `PR-15.4a` | Lane B Rules | `chore/assistant-settings-editor-rules` | Planned | — | Rules/tests | `0 B` | `4f3d931e` key-level rules |
| `PR-15.4b` | Lane A + UI | `feat/assistant-admin-progressive-disclosure` | Planned | `at merge` | `>= baseline` | `<= 1,162,000 B` | `4f3d931e` R2 |
