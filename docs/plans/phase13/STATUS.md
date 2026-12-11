# حالة التنفيذ (Phase 13 Status Tracker)

> **Baseline:** After Phase 12 (`ADR-152`).
> **Status:** **Proposed (Plan-Only).**

## 1. بوابات المالك (Owner Gates)
- [ ] **Gate 1 (`PR-13.1`):** Owner runs `npx wrangler deploy` for `readings_syncer.js`.
- [ ] **Gate 2 (`PR-13.2`, `13.3`, `13.4b`):** Owner reviews `320 px` / `400 px` / `1400 px` RTL/LTR screenshots.
- [ ] **Gate 3 (`PR-13.4a`):** Owner OK + `@coderabbitai full review` + `deploy-rules` green before `PR-13.4b`.

## 2. حزم التنفيذ (Execution Table)

| Packet | Lane | Branch / PR | Status | Reserved ADR | CodeScene | Gzip | Notes |
|---|---|---|---|---|---|---|---|
| `PR-13.1` | Lane B | `fix/readings-coptic-eve-and-pipeline` | Planned | `ADR-153` | `>= baseline` | `<= 1,162,000 B` | `1ab11904`, `38758c62`, `439065ca` |
| `PR-13.2` | Lane A + UI | `feat/readings-header-bidi-and-semantics` | Planned | `ADR-154` | `>= baseline` | `<= 1,162,000 B` | `83823af2` R1, `2b44cfcc`, `afc2457a` |
| `PR-13.3` | Lane A + UI | `feat/home-schedule-season-banner-freshness` | Planned | `ADR-155` | `>= baseline` | `<= 1,162,000 B` | `666b5296` R1, `b2e5278a` R1, `bfa1e306`, `8c5b73b1` R1 |
| `PR-13.4a` | Lane B Rules | `chore/hall-booking-contact-rules` | Planned | — | Rules/tests | `0 B` | `2e7b0825` (`preferredTime`, `deceasedName`) |
| `PR-13.4b` | Lane A + UI | `feat/education-filters-contact-hall-booking` | Planned | `ADR-156` | `>= baseline` | `<= 1,162,000 B` | `f9607bf2`, `2e7feee6`, `2e7b0825` R1 |
| `PR-13.5` | Lane A | `feat/bilingual-links-seo-og-and-titles` | Planned | `ADR-157` | `>= baseline` | `<= 1,162,000 B` | `57c648c9`, `e85150ce`, `99a3b682`, `14315e5f`, `75475a82` |
| `PR-13.6` | Lane B Android | `feat/android-applinks-and-forced-update` | Planned | `ADR-158` | `>= baseline` | `0 B` Web | `86a3ec16`, `aa7cfdf5` |
