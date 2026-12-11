# حالة التنفيذ (Phase 13 Status Tracker)

> **Baseline:** After Phase 12 (ADR at that merge).
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-13.1`):** Owner runs `npx wrangler deploy` for `readings_syncer.js`.
- [ ] **Gate 2 (`PR-13.2`, `13.3`, `13.4b`):** Owner reviews `320 px` / `400 px` / `1400 px` RTL/LTR screenshots.
- [ ] **Gate 3 (`PR-13.4a`):** Owner OK + `@coderabbitai full review` + `deploy-rules` green before `PR-13.4b`.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-13.1` | Lane B | `fix/readings-coptic-eve-and-pipeline` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `1ab11904`, `38758c62`, `439065ca` |
| `PR-13.2` | Lane A + UI | `feat/readings-header-bidi-and-semantics` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `83823af2` R1, `2b44cfcc`, `afc2457a` |
| `PR-13.3` | Lane A + UI | `feat/home-schedule-season-banner-freshness` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `666b5296` R1, `44f2b997` |
| `PR-13.4a` | Lane B Rules | `chore/hall-booking-contact-rules` | Planned | — | Rules/tests | `0 B` | `2e7b0825` (`preferredTime`, `deceasedName`) |
| `PR-13.4b` | Lane A + UI | `feat/education-filters-contact-hall-booking` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `2e7b0825` R1, `10c3cf25`, `e1fae7a4`, `c261845e`, `b5977649` |
| `PR-13.5` | Lane A | `feat/bilingual-links-seo-og-and-titles` | Planned | at merge | `>= baseline` | `<= 1,162,000 B` | `57c648c9`, `22c373b8` |
| `PR-13.6` | Lane B Android | `feat/android-applinks-and-forced-update` | Planned | at merge | `>= baseline` | `0 B` Web | `86a3ec16`, `aa7cfdf5` |
