# المرحلة الخامسة عشرة — دقة المساعد الذكي، تكافؤ أندرويد، واستعادة الأخطاء (Phase 15 — AI Assistant Accuracy, Android Parity & Recovery)

> **Baseline:** After Phase 14 (ADR assigned when Phase 14 merges). Latest on `main` today: `ADR-142`.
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
  P14["Phase 14 Merged"] --> PR1["PR-15.1 (Lane B Worker/UI)\nTyped Recovery, Quota Sync & Persist Chat"]
  PR1 --> PR2["PR-15.2 (Lane A)\nScheduleSnapshot, Fasts, Readings & History Key"]
  PR2 --> PR3["PR-15.3 (Lane B Worker)\nAndroid Grounding KV & Concurrency"]
  PR3 --> W3["Owner: npx wrangler deploy"]
  W3 --> PR4a["PR-15.4a (Lane B Rules Only)\nKey-Level Editor Access on settings/assistant"]
  PR4a --> PR4b["PR-15.4b (Lane A + UI)\nAssistant Admin Progressive Disclosure & FAQs"]
```

| PR | Lane | Branch | ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-15.1` | Lane B | `feat/assistant-recovery-quota-and-persist` | at merge | `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` *(+ `0958e56b` fallback, `1d516194`, `719b0610`)*, `6a1929c5-3d7c-4794-a14a-5e34af16e387`, `26e7ea45-34b9-4770-a452-39dc957444e8` | [Recovery R1](https://stitch.google.com/projects/10218558241079230451?node-id=6203fd24471b435a9c3e9a0620888129) |
| `PR-15.2` | Lane A | `feat/assistant-liturgical-and-schedule-parity` | `at merge` | `794254dc-a8e9-4455-a52f-7ba0e2e10eb1`, `5041573c-cf77-426b-b99d-b2c14dadffde`, `a5cba28a-aa55-477b-b2ab-ac40fe7e43b2`, `d19d81ef-6cd8-45a5-a5a9-153cb5676397` | — |
| `PR-15.3` | Lane B | `feat/assistant-worker-grounding-and-kv` | at merge | `924444e9-5eb6-431f-bf11-3ed50b901145` *(+ `169ecef4`)*, `cdc2d0dd-60a1-4da0-bd3d-973435338aad`, `f6191b7a-b554-4d87-8f6a-263e5d698909`, `aa91636b-3be9-40c7-b75a-60e8b7ae5971` | — |
| `PR-15.4a` | Lane B Rules | `chore/assistant-settings-editor-rules` | — | `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` (rules part) | — |
| `PR-15.4b` | Lane A + UI | `feat/assistant-admin-progressive-disclosure` | `at merge` | `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` (**R2**) | [Admin R2](https://stitch.google.com/projects/8707136718920397612?node-id=63ba929fda0a45cdb337e780c6b740b1) |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. أعداد الـ loops من خريطة insight→loop في 11 ديسمبر 2026. `--insight` يقبل معرّفات مفصولة بفاصلة. أمر `generate solutions` هو البدء. أوامر `edit loop` تُشغَّل بعد فتح PR الحزمة فقط. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review). قواعد `4f3d931e` تبقى `PR-15.4a`؛ أغلق أي PR يمس `firestore.rules`.

### `PR-15.2`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `HoDj1bYWuW0` (4) — all four insights are on this loop.
- **Insights:** `794254dc-a8e9-4455-a52f-7ba0e2e10eb1`, `5041573c-cf77-426b-b99d-b2c14dadffde`, `a5cba28a-aa55-477b-b2ab-ac40fe7e43b2`, `d19d81ef-6cd8-45a5-a5a9-153cb5676397`

```bash
stitch generate solutions --insight 794254dc-a8e9-4455-a52f-7ba0e2e10eb1,5041573c-cf77-426b-b99d-b2c14dadffde,a5cba28a-aa55-477b-b2ab-ac40fe7e43b2,d19d81ef-6cd8-45a5-a5a9-153cb5676397 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop HoDj1bYWuW0 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-15.4b`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `HoDj1bYWuW0` (1)
- **Insights:** `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` (`HoDj1bYWuW0`, UI half only)

```bash
stitch generate solutions --insight 4f3d931e-9532-4a53-b71d-1a9e2f3f4044 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop HoDj1bYWuW0 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **ADR-034 (Sentry):** Never log assistant questions or user text in Sentry; narrow Sentry filtering on expected quota/429 rejections.
- **Worker Deploy:** المالك يشغّل `npx wrangler deploy` بعد `PR-15.1` و`PR-15.3`. النشر اليدوي؛ `PR-17.3` مُسقَط.
- **Workers Free (`PR-15.3`):** `f6191b7a` — طلب JWT مزوّر يكتب `PUSH_KV` قبل التحقق من التوقيع ويقدر يستنفد 1,000 كتابة KV/يوم. لا كتابة KV قبل التحقق والتحديد. `aa91636b`: لا تبتلع أخطاء `readings_syncer.js` ولا استثناءات `/assistant` بلا Sentry. ابقَ تحت سقف 50 subrequest.
- **Rules Gate (`PR-15.4a`):** `settings/assistant` كتابته `isOwner()` أصلًا (`firestore.rules`). `validAssistant` (حوالي السطر 779) مفاتيحها: `model`, `instructions`, `topics`, `refusalAr`, `refusalEn`, `welcomeAr`, `welcomeEn`, `suggestionsAr`, `suggestionsEn`, `showSuggestions`, `faithReplyAr`, `faithReplyEn`, `sourceDomains`, `mentionUnconfirmed`, `maxChars`, `perMinute`, `perDay`, `perDaySeason`, `exceptionalSeasons`, `perSession`, `updatedAt`, `updatedBy`. لا مفتاح `quota` ولا `allowedDomains`. حدود المعدل هي `perMinute` / `perDay` / `perDaySeason` / `perSession` / `maxChars`. قائمة النطاقات هي `sourceDomains`. إن مُنح `editor` مفاتيح نص، أبقِ `model` و`sourceDomains` وحدود الأرقام و`exceptionalSeasons` لـ `isOwner()` مع اختبارات قبول/رفض.
- **Screenshot Gate:** `PR-15.1` and `PR-15.4b` require `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
