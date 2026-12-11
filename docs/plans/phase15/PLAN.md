# المرحلة الخامسة عشرة — دقة المساعد الذكي، تكافؤ أندرويد، واستعادة الأخطاء (Phase 15 — AI Assistant Accuracy, Android Parity & Recovery)

> **Baseline:** After Phase 14 (`ADR-163`).
> **Status:** **Proposed (Plan-Only — Execute after Phase 14).**
> **Source:** Stitch Loops `HoDj1bYWuW0`, `2XEOJeEhyw8`, `jOZPZAuKvRs`, `lX5UrfGy1MI`, `su8Orm7sTUY`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-15.1`, `15.3`, `15.4a` → **Lane B**; `PR-15.2`, `15.4b` → **Lane A** | Worker KV/concurrency and `firestore.rules` stay human-gated |
| Override (`4f3d931e`) | **Pick R2** (keep single `settings/assistant` doc + progressive disclosure + inline FAQs + key-level rules) | Avoids splitting into new collections while empowering editor servants |
| Error Recovery (`dd5467f3`) | **Pick R1** + incorporate secondary Gemini model fallback from `0958e56b` | Handles 503 overload, 24h App Check lockouts, offline & zero quota cleanly |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P14["Phase 14 Merged"] --> PR1["PR-15.1 (Lane B Worker/UI | ADR-164)\nTyped Recovery, Quota Sync & Persist Chat"]
  PR1 --> PR2["PR-15.2 (Lane A | ADR-165)\nScheduleSnapshot, Fasts, Readings & History Key"]
  PR2 --> PR3["PR-15.3 (Lane B Worker | ADR-166)\nAndroid Grounding KV & Concurrency"]
  PR3 --> W3["Owner: npx wrangler deploy"]
  W3 --> PR4a["PR-15.4a (Lane B Rules Only)\nKey-Level Editor Access on settings/assistant"]
  PR4a --> PR4b["PR-15.4b (Lane A + UI | ADR-167)\nAssistant Admin Progressive Disclosure & FAQs"]
```

| PR | Lane | Branch | Reserved ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-15.1` | Lane B | `feat/assistant-recovery-quota-and-persist` | `ADR-164` | `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` *(+ `0958e56b` fallback, `1d516194`)*, `6a1929c5-3d7c-4794-a14a-5e34af16e387`, `26e7ea45-34b9-4770-a452-39dc957444e8` | [Recovery R1](https://stitch.google.com/projects/10218558241079230451?node-id=6203fd24471b435a9c3e9a0620888129) |
| `PR-15.2` | Lane A | `feat/assistant-liturgical-and-schedule-parity` | `ADR-165` | `794254dc-a8e9-4455-a52f-7ba0e2e10eb1`, `5041573c-cf77-426b-b99d-b2c14dadffde`, `a5cba28a-aa55-477b-b2ab-ac40fe7e43b2`, `d19d81ef-6cd8-45a5-a5a9-153cb5676397` | — |
| `PR-15.3` | Lane B | `feat/assistant-worker-grounding-and-kv` | `ADR-166` | `924444e9-5eb6-431f-bf11-3ed50b901145` *(+ `169ecef4`)*, `cdc2d0dd-60a1-4da0-bd3d-973435338aad` | — |
| `PR-15.4a` | Lane B Rules | `chore/assistant-settings-editor-rules` | — | `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` (rules part) | — |
| `PR-15.4b` | Lane A + UI | `feat/assistant-admin-progressive-disclosure` | `ADR-167` | `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` (**R2**) | [Admin R2](https://stitch.google.com/projects/8707136718920397612?node-id=63ba929fda0a45cdb337e780c6b740b1) |

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **ADR-034 (Sentry):** Never log assistant questions or user text in Sentry; narrow Sentry filtering on expected quota/429 rejections.
- **Worker Deploy:** Owner runs `npx wrangler deploy` after `PR-15.1` and `PR-15.3`.
- **Rules Gate (`PR-15.4a`):** Keep owner-only keys (`model`, `quota`, `allowedDomains`) strictly protected from `editor` role; include accept/reject emulator tests.
- **Screenshot Gate:** `PR-15.1` and `PR-15.4b` require `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
