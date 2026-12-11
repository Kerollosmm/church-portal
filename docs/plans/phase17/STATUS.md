# حالة التنفيذ (Phase 17 Status Tracker)

> **Baseline:** After Phase 16 (ADR at that merge). Latest on `main`: `ADR-142`.
> **Status:** **Proposed (Plan-Only).** `PR-17.3` Dropped.

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-17.1`):** موافقة المالك + `@coderabbitai full review` + `npx wrangler deploy` اليدوي قبل تشديد القواعد. ميزانية subrequest/KV.
- [ ] **`PR-17.3`:** مُسقَط. لا سر Cloudflare في GitHub.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-17.1` | Lane B | `security/web-push-worker-proxy-and-rules` | Planned | `at merge` | `>= baseline` | `<= 1,162,000 B` | `a2112301` |
| `PR-17.2` | Lane B | `chore/ci-security-pinning-and-gates` | Planned | `at merge` | — | — | `40c34b79`, `8a3bc0f9`, `9d05d318`, `dc1f63e2`, `218d64d5`, `2291a209`, `4cff806e` |
| `PR-17.3` | — | — | **Dropped** | — | — | — | قرار المالك: wrangler يدوي. `3dddafb8` يُغلق |
| `PR-17.4` | Lane B | `refactor/remove-dead-code-and-shims` | Planned | at merge | Improves | Shrinks | `pubspec.yaml`; `08fd8a55` |
| `PR-17.5a` | Lane A | `refactor/admin-dedup-mixins-and-sync` | Planned | `at merge` | Improves | `<= 1,162,000 B` | `3d746f5c`, `71bc1d3b`, `d011e566`, `92028615` |
| `PR-17.5b` | Lane A | `refactor/readings-and-doc-editor-helpers` | Planned | `at merge` | Improves | `<= 1,162,000 B` | `157cc533`, `909bab26` |
