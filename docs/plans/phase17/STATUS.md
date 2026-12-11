# حالة التنفيذ (Phase 17 Status Tracker)

> **Baseline:** After Phase 16 (`ADR-172`).
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-17.1`):** Owner OK + `@coderabbitai full review` + `npx wrangler deploy` before rules tightening.
- [ ] **Gate 2 (`PR-17.3`):** Owner sets `CLOUDFLARE_API_TOKEN` secret in GitHub repository settings.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | Reserved ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-17.1` | Lane B | `security/web-push-worker-proxy-and-rules` | Planned | `ADR-173` | `>= baseline` | `<= 1,162,000 B` | `a2112301` |
| `PR-17.2` | Lane B | `chore/ci-security-pinning-and-gates` | Planned | `ADR-174` | — | — | `40c34b79`, `8a3bc0f9`, `9d05d318`, `dc1f63e2`, `218d64d5`, `2291a209`, `4cff806e` |
| `PR-17.3` | Lane B | `chore/worker-ci-deploy-pipeline` | Planned | `ADR-175` | — | — | `3dddafb8` |
| `PR-17.4` | Lane A | `refactor/remove-dead-code-and-shims` | Planned | `ADR-176` | Improves | Shrinks | `08fd8a55`, `8465bd98`, `f1b7f867`, `54bf856d`, `5f8c2ea2`, `626176d8` |
| `PR-17.5a` | Lane A | `refactor/admin-dedup-mixins-and-sync` | Planned | `ADR-177` | Improves | `<= 1,162,000 B` | `3d746f5c`, `71bc1d3b`, `d011e566`, `92028615` |
| `PR-17.5b` | Lane A | `refactor/readings-and-doc-editor-helpers` | Planned | `ADR-178` | Improves | `<= 1,162,000 B` | `157cc533`, `909bab26` |
