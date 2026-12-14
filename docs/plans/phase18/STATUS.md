# Phase 18 — Status Tracker

> **Baseline:** After Phase 17
> **Status:** Planned (2026-12-14 Replan)

## Owner Gates
- [ ] **Gate 1 (`P18-2`):** Approve `firestore.rules` changes for `settings/contact` retired subtypes & internal link validation; `firebase deploy --only firestore:rules` after merge.
- [ ] **Gate 2 (`P18-5a`):** Approve `firestore.rules` changes for `settings/assistant` editor access & validation; `firebase deploy --only firestore:rules` after merge.
- [ ] **Gate 3 (`P18-9`):** Confirm gating `/news` under `Sections.alerts` (no rules change) vs separate `Sections.news` key.
- [ ] **Gate 4 (`P18-10`):** Approve protected «التبرعات» `DonationInfoCard` schema & `firestore.rules` (`U+001E` single-regex packing); confirm zero seeded numbers (`firebase deploy --only firestore:rules` after merge).

## Execution Table

| Bundle | Lane | Est. Lines | Insight IDs | Status | PR / SHA | Gzip / Notes |
|---|---|---:|---|---|---|---|
| `P18-1` | Lane A | ~335L | `335d4a07`, `334ae13c`, `2728fdfc`, `16df4489`, `ad9cd933` | Planned | — | Contact queue & inbox concurrency |
| `P18-2` | Lane B | ~270L | `07ed1670`, `b7916515` | Planned | — | `firestore.rules` subtypes & links |
| `P18-3a` | Lane A | ~325L | `09d2d561`, `7e6ed826`, `a610f4e4`, `279ae8d3`, `b86903ae`, `81cf9ff8`, `41bb7072`, `1bb085ce` | Planned | — | Web push sync & clickable inbox |
| `P18-3b` | Lane A | ~310L | `c3c65f80`, `33f28b1b`, `392ffb0a`, `b0a2a42f` | Planned | — | PWA toast & platform install steps |
| `P18-4a` | Lane A | ~290L | `26e7ea45`, `6a1929c5` *(C)*, `94e294be` *(C)* | Planned | — | Assistant session & Android parity |
| `P18-4b` | Lane A | ~310L | `5041573c`, `d19d81ef`, `794254dc` *(C)*, `a5cba28a` *(C)*, `137e3906` *(C)* | Planned | — | Assistant client grounding parity |
| `P18-5a` | Lane B | ~120L | `4f3d931e` *(R)*, `ad168503` *(R)* | Planned | — | `firestore.rules` assistant settings |
| `P18-5b` | Lane A | ~240L | `4f3d931e` *(U)*, `ad168503` *(U)* | Planned | — | Assistant admin FAQ & disclosure |
| `P18-6a` | Lane A | ~380L | `168a03dd`, `1d348a32`, `26b1e15c`, `8942ec3b`, `f980746e`, `65fc7233`, `098aa856` | Planned | — | Custom pages admin & preview |
| `P18-6b` | Lane A | ~360L | `2b0ef45b`, `e10ff6c8`, `b74df386`, `90657417` | Planned | — | Custom pages RTL & Home R2 |
| `P18-7` | Lane A | ~390L | `0c83892a`, `67a65162`, `8a5cd1a3`, `70e7d394` *(C)*, `61fb307f` | Planned | — | Readings picker, dark, collapse, verses |
| `P18-8a` | Lane A | ~380L | `043bc3b6`, `07dec472`, `1aad692e`, `d4fefa89`, `aba2de8d`, `017f87d5` | Planned | — | Search filters & 404 recovery |
| `P18-8b` | Lane A | ~340L | `68141a0e`, `1e29cfb7`, `8a2fcf60`, `a9b13716`, `0ecc4e9f` | Planned | — | URL sync, bounded ICS & rich share |
| `P18-8c` | Lane A | ~360L | `3458906d`, `0916bec1`, `e4ddfcd9`, `bfc573fb`, `88d7fcd3` | Planned | — | Nav, About anchors, gallery, OG |
| `P18-9` | Lane A* | ~220L | `6d50d375` | Planned | — | `/news` archive (`+2k-6k reads/day`) |
| `P18-10` | Lane B | ~280L | `c698783f` | Planned | — | Protected «التبرعات» structured card |
