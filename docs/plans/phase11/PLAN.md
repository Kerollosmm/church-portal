# المرحلة الحادية عشرة — أعطال الإنتاج الحرجة، تباين الألوان، وموثوقية الإشعارات (Phase 11 — Critical Production Crashes, Contrast & Push Reliability)

> **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR: `ADR-142`; Phase 10 `#283`–`#288` merged).
> **Status:** **Proposed (Plan-Only — Awaiting Day-0 merge of `PR #282` & Stitch cleanup).**
> **Source:** Synthesized from Stitch Loop (`maximos-domadios-church`), plus Phase 10 live QA issues `#289` and `#290`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Day-0 Prerequisite | Merge [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) + run [cleanup](../stitch-roadmap/DISMISSED-AND-CLOSED.md) | Clears `68150e99` and prevents duplicate Stitch PRs |
| Execution Lanes | `PR-11.1`, `11.2`, `11.4` → **Lane A**; `PR-11.3`, `11.5` → **Lane B** | Workers (`wrangler deploy`) and hotspots (`season_preset.dart`, `doc_editor.dart`) stay human-gated |
| Visual Choice (`PR-11.2`) | Pick **R1** (`pal.primary`/`pal.ink` + `onAlert`) | Preserves Golden Hour translucent admin AppBar |
| Visual Choice (`PR-11.4`) | Pick **R1** (inline permission gate + unified card) | Keeps 320px RTL clean; `.ics` already exists |
| Visual Choice (`PR-11.5`) | Pick **R1** (payload-aware clearing via `DocEditor`) | Single-step save for non-technical servants |
| Protected Areas | Zero edits to «قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد», admin accounts, App Check | Standing rules in `AGENTS.md` |

---

## 1. فهرس الملفات (Directory Index)

| File | Purpose |
|---|---|
| [PLAN.md](PLAN.md) | Overview, PR stack, Stitch Insight & Canvas mapping, global gates |
| [STATUS.md](STATUS.md) | Prerequisites, serial PR tracker, CodeScene & gzip ceilings |
| [HANDOFF.md](HANDOFF.md) | Worktree rules, Worker deploy handoff, verification commands, loop breaker |
| [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) | Symbol-first navigation and core guardrails |
| [PR-11.1-drawer-context-and-deferred-retry.md](PR-11.1-drawer-context-and-deferred-retry.md) | **PR-11.1 (`ADR-143`, Lane A):** Drawer `hostContext`, offline deferred retry/timeout, contact honeypot focus |
| [PR-11.2-admin-appbar-and-holyweek-contrast.md](PR-11.2-admin-appbar-and-holyweek-contrast.md) | **PR-11.2 (`ADR-144`, Lane A + Screenshots):** Admin AppBar contrast + Holy Week `onAlert` / `readableOn` |
| [PR-11.3-push-queue-livelock-and-conflicts.md](PR-11.3-push-queue-livelock-and-conflicts.md) | **PR-11.3 (`ADR-145`, Lane B Worker):** Push queue livelock, HTTP 400 conflict, retries, `nid` catch-up, announcement gate |
| [PR-11.4-honest-reminders-permission-and-notifications.md](PR-11.4-honest-reminders-permission-and-notifications.md) | **PR-11.4 (`ADR-146`, Lane A + Screenshots):** Honest reminder permission gate + `/notifications` state-gated UX |
| [PR-11.5-phase10-qa-and-today-staged-live.md](PR-11.5-phase10-qa-and-today-staged-live.md) | **PR-11.5 (`ADR-147`, Lane B Hotspots):** Staged live clearing in `DocEditor`, `#289`, `#290`, hidden `replaceDates` guard |

---

## 2. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  D0["Day-0: PR #282 Merged\n+ Stitch Cleanup"] --> PR1["PR-11.1 (Lane A | ADR-143)\nDrawer, Deferred Retry & Honeypot"]
  PR1 --> PR2["PR-11.2 (Lane A + UI | ADR-144)\nAdmin AppBar & Holy Week Contrast"]
  PR2 --> PR3["PR-11.3 (Lane B Worker | ADR-145)\nPush Queue, Conflicts, Retries & Nid"]
  PR3 --> W3["Owner: npx wrangler deploy"]
  W3 --> PR4["PR-11.4 (Lane A + UI | ADR-146)\nHonest Reminders & /notifications UX"]
  PR4 --> PR5["PR-11.5 (Lane B Hotspots | ADR-147)\nToday Staged Live + #289 + #290 + replaceDates"]
```

| PR | Lane | Branch | Stitch Insights & GitHub Issues | Canvas Links |
|---|---|---|---|---|
| `PR-11.1` | Lane A | `fix/drawer-deferred-retry-honeypot` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` *(+ dupes `91acb3c1`, `55439060`)*, `22e435c1-ca0d-4391-9507-c8f388586638` *(+ `b8c9b660`)*, `673da120-dc89-40cc-874b-a43ae6aeb861` | — |
| `PR-11.2` | Lane A + UI | `fix/admin-appbar-and-holyweek-contrast` | `7935f75c-7c0a-4dba-8808-c63dadea3033` *(+ dupes `61d21d3a`, `52e78c4b`)*, `0d151274-d1cf-43a0-93e5-b8a8a1b1e3b1` | [AppBar R1](https://stitch.google.com/projects/5666297120158196176?node-id=38e9946d96a34d37a6f7e668807d95bb) · [HolyWeek R1](https://stitch.google.com/projects/12566944978289676219?node-id=4cad8083b87a495c86b27922dcce382a) |
| `PR-11.3` | Lane B | `fix/worker-push-livelock-retries-seasons` | `519b09c1-6e29-4e4d-a480-8c713ea863a3`, `5bf03607-f432-4e80-bbb1-7e96126cbf9c`, `cbbfdbd2-25b4-4168-b4e8-adc4e3d0c151`, `df89814a-c599-42d0-bc1e-2367a25ae475`, `9586af91-c7f2-493f-8161-6a18398ce7e8` | — |
| `PR-11.4` | Lane A + UI | `feat/honest-reminders-and-notifications-ux` | `b63c9a2d-42b0-4901-8914-6e7a83815942` *(+ `eb839112`)*, `f3274eb1-1322-4bed-a6a7-92db87d5530f` *(+ `7146ca05`)* | [Reminders R1](https://stitch.google.com/projects/14764097273897559868?node-id=17259b8558d74cb2b9e78305498dad17) · [Notifs R1](https://stitch.google.com/projects/5790941145819810104?node-id=b41da335cb3c4ae8ae3d0ff82dc0986b) |
| `PR-11.5` | Lane B | `fix/today-staged-live-and-phase10-qa` | `d1448f26-976e-437c-b373-86d0d1887b5c`, `c879a923-3b10-4ce8-9a85-d43ec52a6ad1`, GitHub [`#289`](https://github.com/Kerollosmm/church-portal/issues/289), GitHub [`#290`](https://github.com/Kerollosmm/church-portal/issues/290) | [Today R1](https://stitch.google.com/projects/2001901771449505778?node-id=0f4332df2d874e908eb8d5ab538d841d) |

---

## 3. الثوابت والضوابط العالمية (Global Gates)

- **Web Bundle Ceiling:** `node tool/check_web_bundle.mjs build/web` `<= 1,162,000 B` gzip `-9`, `0` deferred leaks.
- **CodeScene Baselines:** New files `10.0`; zero drops on touched files (`push_reminders.js >= 6.77`, `season_preset.dart >= 6.69`). Run `pre_commit_code_health_safeguard` before every commit.
- **PR Size:** `<= ~400` non-test, non-generated lines per PR.
- **Docs & ADR (ADR-035):** Update `docs/memory-bank/` (`10-decisions-and-history.md` for `ADR-143`–`ADR-147`), `documentation/` (Arabic), and `docs/plans/phase11/STATUS.md` in the same PR.
- **Screenshot Gate:** Required for `PR-11.2` and `PR-11.4` (`320 px`, `400 px`, `1400 px` RTL Arabic & LTR English, `0` overflows, `0` console errors).
