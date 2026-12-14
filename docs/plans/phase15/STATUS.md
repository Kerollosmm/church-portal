# Phase 15 — Status Tracker

> **Baseline:** `origin/main` @ `b23059a0` (`ADR-195`)
> **Status:** Planned (2026-12-14 Replan)

## Owner Gates
- [ ] **Gate 1 (`P15-1`):** Verify failing security tests exist BEFORE fix commits; approve Worker security changes.
- [ ] **Gate 2 (`P15-2`..`P15-5`):** Approve Worker cron budget, grounding, and `admin_inbox_*` admin JWT verification.
- [ ] **Gate 3 (Post `P15-5` Merge):** Owner runs `npx wrangler deploy` **ONCE** for all Phase 15 Worker changes.

## Execution Table

| Bundle | Lane | Est. Lines | Insight IDs | Status | PR / SHA | Gzip / Notes |
|---|---|---:|---|---|---|---|
| `P15-1` | Lane B | ~340L | `c83aa226`, `c9861f66`, `6688f6ac`, `f7264e9b`, `09e2fdf7`, `ce5f9a0c` | Planned | — | Worker security (failing test first) |
| `P15-2` | Lane B | ~395L | `70af8d66`, `54aa5d0b`, `8bbe1333`, `baa28683`, `5bf03607`, `aa91636b`, `894b5a33` | Planned | — | 42-subrequest cron ledger + TTL purge |
| `P15-3` | Lane B | ~320L | `ee15d021`, `626176d8`, `70e7d394` *(Worker)* | Planned | — | Readings lookahead + shared parser |
| `P15-4a` | Lane B | ~380L | `cbbfdbd2`, `737e2b80`, `0e29a13d`, `5f764c84`, `137e3906` *(W)*, `a5cba28a` *(W)*, `794254dc` *(W)* | Planned | — | Grounding pagination & parity |
| `P15-4b` | Lane B | ~340L | `9d3fc068`, `df89814a` *(W)*, `6a1929c5` *(W)*, `94e294be` *(W)* | Planned | — | Season reminders & Gemini status/quota |
| `P15-5` | Lane B | ~180L | `0c6bbc15` *(P1)* | Planned | — | Admin inbox alerts (`npx wrangler deploy` after) |
| `P15-6` | Lane A | ~365L | `e0fb6a16` *(P1)*, `5106610a` *(P1)*, `bd9a68f8` *(P1)*, `b4515d72` | Planned | — | Stuck banner, inbox query, write timeouts |
