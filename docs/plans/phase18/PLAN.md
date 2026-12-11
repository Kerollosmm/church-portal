# المرحلة الثامنة عشرة (اختيارية) — تكافؤ المنافسين (Phase 18 — Optional Competitor Parity)

> **Baseline:** After Phase 17 (`ADR-178`).
> **Status:** **Optional / Plan-Only — Requires Explicit Owner Go/No-Go Decision for Each PR.**
> **Source:** Stitch Loop `mViKaBUU1Uo` (`Achieve Competitor Parity`).

---

## 0. قرارات المالك وبوابة الموافقة (Owner Go/No-Go Gate)

هذه المرحلة اختيارية بالكامل لأنها تضيف ميزات جديدة مقارنة بالبوابة الحالية (بث مباشر `/live`، أرشيف أخبار `/news`، ومشغل وسائط مدمج `media` block). يُنفّذ كل PR فقط إذا أراد المالك الميزة فعلاً:

| PR | Feature | Choice | Why / Constraint |
|---|---|---|---|
| `PR-18.1` | `/live` Broadcast Hub (`d3d5f7d9`) | **Pick R1** (keyless YouTube uploads playlist) | Zero GitHub Action cron maintenance; deferred route |
| `PR-18.2` | `/news` Archive (`6d50d375`) | **Pick R1** (extend existing `alerts` collection) | Avoids creating a separate `news_posts` Firestore collection |
| `PR-18.3` | Embedded Media Block (`6cffc68b`) | **Pick R1** (click-to-load YouTube/SoundCloud/Drive block) | Deferred editor + strict CSP & Firestore rules allowlist |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  G["Owner Go/No-Go Gate"] --> PR1["PR-18.1 (ADR-179)\nDeferred /live Hub"]
  PR1 --> PR2["PR-18.2 (ADR-180)\nDeferred /news Archive on alerts"]
  PR2 --> PR3["PR-18.3 (ADR-181)\nClick-to-Load Media Page Block"]
```

| PR | Lane | Branch | Reserved ADR | Stitch Insight | Canvas Links |
|---|---|---|---|---|---|
| `PR-18.1` | Owner Gate → Lane A/B | `feat/live-broadcast-hub` | `ADR-179` | `d3d5f7d9-afed-4203-aa1c-dab9b82734ee` (**R1**) | [Live R1](https://stitch.google.com/projects/12225651067681261823?node-id=588839f34fc5402eb27b68669b9321d4) |
| `PR-18.2` | Owner Gate → Rules + Lane A | `feat/news-archive-on-alerts` | `ADR-180` | `6d50d375-3c27-4b67-b39a-3cb1d31e78e9` (**R1**) | [News R1](https://stitch.google.com/projects/15879464910779682391?node-id=14ca82b478c843da8b41043da60f2b39) |
| `PR-18.3` | Owner Gate → Rules/CSP + Lane A | `feat/custom-page-media-block` | `ADR-181` | `6cffc68b-9482-4cc0-8dba-a7dac718028c` (**R1**) | [Media R1](https://stitch.google.com/projects/8923955341565201461?node-id=06e95052adc6498382b45c1d43e6f14b) |

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Deferred Routes (Rule 12):** `/live`, `/news`, and admin media block editor MUST be `deferred as ...` with `0` leaks in `check_web_bundle.mjs`.
- **Feature Toggles (Rule 6):** Each public surface must belong to `Sections` and disappear completely when off.
- **Rules & CSP:** Split `firestore.rules` updates into rules-only pre-PRs if touching `alerts` or `validPageBlock`; verify `firebase.json` CSP `frame-src` allowlist.
- **Screenshot Gate:** `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
