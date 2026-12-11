# المرحلة الثامنة عشرة (اختيارية) — تكافؤ المنافسين (Phase 18 — Optional Competitor Parity)

> **Baseline:** After Phase 17 (ADR assigned when Phase 17 merges). Latest on `main` today: `ADR-142`. `PR-17.3` لا يُنفَّذ قبل هذه المرحلة.
> **Status:** **Optional / Plan-Only — Requires Explicit Owner Go/No-Go Decision for Each PR.**
> **Source:** Stitch Loop `mViKaBUU1Uo` (`Achieve Competitor Parity`).

---

## 0. قرارات المالك وبوابة الموافقة (Owner Go/No-Go Gate)

هذه المرحلة اختيارية بالكامل (بث `/live`، أرشيف `/news`، بلوك وسائط). يُنفَّذ كل PR فقط بموافقة المالك. قارئ الكتاب، ومكتبة العظات، وتصدير Excel للوارد، والنص الإنجليزي الكامل للقطمارس مرفوضة في [DISMISSED-AND-CLOSED.md](../stitch-roadmap/DISMISSED-AND-CLOSED.md) ولا تُضاف هنا. `PR-18.3` بلوك تحميل بالنقر فقط، لا كتالوج وسائط.

| PR | Feature | Choice | Why / Constraint |
|---|---|---|---|
| `PR-18.1` | `/live` Broadcast Hub (`d3d5f7d9`) | **Pick R1** (keyless YouTube uploads playlist) | Zero GitHub Action cron maintenance; deferred route |
| `PR-18.2` | `/news` Archive (`6d50d375`) | **Pick R1** (extend existing `alerts` collection) | Avoids creating a separate `news_posts` Firestore collection |
| `PR-18.3` | Embedded Media Block (`6cffc68b`) | **Pick R1** (click-to-load YouTube/SoundCloud/Drive block) | Deferred editor + strict CSP & Firestore rules allowlist |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  G["Owner Go/No-Go Gate"] --> PR1["PR-18.1 (ADR at merge)\nDeferred /live Hub"]
  PR1 --> PR2["PR-18.2 (ADR at merge)\nDeferred /news Archive on alerts"]
  PR2 --> PR3["PR-18.3 (ADR at merge)\nClick-to-Load Media Page Block"]
```

| PR | Lane | Branch | ADR | Stitch Insight | Canvas Links |
|---|---|---|---|---|---|
| `PR-18.1` | Owner Gate → Lane A/B | `feat/live-broadcast-hub` | `at merge` | `d3d5f7d9-afed-4203-aa1c-dab9b82734ee` (**R1**) | [Live R1](https://stitch.google.com/projects/12225651067681261823?node-id=588839f34fc5402eb27b68669b9321d4) |
| `PR-18.2` | Owner Gate → Rules + Lane A | `feat/news-archive-on-alerts` | `at merge` | `6d50d375-3c27-4b67-b39a-3cb1d31e78e9` (**R1**) | [News R1](https://stitch.google.com/projects/15879464910779682391?node-id=14ca82b478c843da8b41043da60f2b39) |
| `PR-18.3` | Owner Gate → Rules/CSP + Lane A | `feat/custom-page-media-block` | `at merge` | `6cffc68b-9482-4cc0-8dba-a7dac718028c` (**R1**) | [Media R1](https://stitch.google.com/projects/8923955341565201461?node-id=06e95052adc6498382b45c1d43e6f14b) |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. كل insight على `mViKaBUU1Uo` (خريطة 11 ديسمبر 2026). لا تبدأ أي أمر قبل موافقة المالك على تلك الحزمة. `--insight` هو البدء. `edit loop` يُشغَّل بعد فتح PR الحزمة فقط. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review).

`PR-18.2` و`PR-18.3`: جزء `firestore.rules` وCSP مسار ب. إن لمس Stitch القواعد أو CSP، أغلق ذلك الـ PR وافصل القواعد في PR خاص. `PR-18.1` هو جزء الواجهة المؤجلة.

### `PR-18.1`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `mViKaBUU1Uo` (1)
- **Insights:** `d3d5f7d9-afed-4203-aa1c-dab9b82734ee` (`mViKaBUU1Uo`)

```bash
stitch generate solutions --insight d3d5f7d9-afed-4203-aa1c-dab9b82734ee -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop mViKaBUU1Uo -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-18.2`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `mViKaBUU1Uo` (1)
- **Insights:** `6d50d375-3c27-4b67-b39a-3cb1d31e78e9` (`mViKaBUU1Uo`, UI slice; rules stay Lane B)

```bash
stitch generate solutions --insight 6d50d375-3c27-4b67-b39a-3cb1d31e78e9 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop mViKaBUU1Uo -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-18.3`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `mViKaBUU1Uo` (1)
- **Insights:** `6cffc68b-9482-4cc0-8dba-a7dac718028c` (`mViKaBUU1Uo`, UI slice; rules and CSP stay Lane B)

```bash
stitch generate solutions --insight 6cffc68b-9482-4cc0-8dba-a7dac718028c -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop mViKaBUU1Uo -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Deferred Routes (Rule 12):** `/live`, `/news`, and admin media block editor MUST be `deferred as ...` with `0` leaks in `check_web_bundle.mjs`.
- **Feature Toggles (Rule 6):** Each public surface must belong to `Sections` and disappear completely when off.
- **Rules & CSP:** Split `firestore.rules` updates into rules-only pre-PRs if touching `alerts` or `validPageBlock`; verify `firebase.json` CSP `frame-src` allowlist.
- **Screenshot Gate:** `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
