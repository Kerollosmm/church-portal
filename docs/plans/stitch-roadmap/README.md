# خريطة طريق Stitch Loop الكاملة — بوّابة الكنيسة (`maximos-domadios-church`)

> **Workspace:** `maximos-domadios-church` (`fe2eaa38-1637-4843-928d-1f3019465e99`) · **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR on `main`: `ADR-142`; Phase 10 `#283`–`#288` merged)
> **Status:** **Plan-Only — التقسيمة محدّثة على الفرع `docs/stitch-roadmap-and-phases-11-18` في [PR #291](https://github.com/Kerollosmm/church-portal/pull/291). لم يُعدَّل أي كود.**
> **Next Sequential Phase:** **Phase 11**. كل PR يسجّل رقمه في `docs/memory-bank/10-decisions-and-history.md` **عند الدمج** (next free ADR after `ADR-142`). لا تُحجز الأرقام `ADR-143`…`ADR-181` مسبقاً حتى لا تنحرف إذا دُمج قرار آخر على `main`.
> **Snapshot:** `stitch find loops -w fe2eaa38-1637-4843-928d-1f3019465e99` و `stitch find insights --limit 1000 -w fe2eaa38-1637-4843-928d-1f3019465e99` في 11 ديسمبر 2026 — **19 loops** (`returnedCount` 19، `isTruncated: false`) و **223 insights** (`returnedCount` 223، `isTruncated: false`): **198 ACTIVE** + **25 RESOLVED**.

لا يوجد مجلد `docs/plans/phase10/` على `main` (المرحلة 10 شُحنت في `#283`–`#288`). حزم `PR-*.md` موجودة لـ Phase 11 فقط. المراحل 12–18 جداول في `PLAN.md` بلا ملفات حزم مستقلة.

---

## 1. ملخص الفرز الشامل (Triage Summary — 19 Loops / 223 Insights)

| التصنيف (Category) | العدد | المصير (Action) | المرجع |
|---|---:|---|---|
| **إجمالي الـ Insights في Stitch Loop** | **223** | **198 ACTIVE** + **25 RESOLVED** عبر **19 Loop** | [catalog](DISMISSED-AND-CLOSED.md) |
| محلوّلة مسبقاً في Stitch (`RESOLVED`) | **25** | مغلقة في Stitch. منها 5 كانت في قائمة «منفذة» وصارت `RESOLVED`: `278bff9b`، `62415515`، `c8ddf0fe`، `c93cddeb`، `d74415da` — لا تُمرَّر إلى `stitch dismiss` | [DISMISSED-AND-CLOSED.md §1](DISMISSED-AND-CLOSED.md#1-منفذة-بالفعل-على-originmain-أو-مفتوحة-في-pr-282) |
| **نشطة (`ACTIVE`) — منفذة على `main` أو مفتوحة في `PR #282`** | **2** | `9a813370` تُغلق الآن (المتبقي في `PR-12.4`). `68150e99` تُغلق بعد دمج `#282` فقط | [DISMISSED-AND-CLOSED.md §1](DISMISSED-AND-CLOSED.md#1-منفذة-بالفعل-على-originmain-أو-مفتوحة-في-pr-282) |
| **نشطة (`ACTIVE`) — مكررة عبر Loops** | **24** | 16 أصلية + 8 من إعادة التشغيل. تُدمج مع الأصل وتُغلق | [DISMISSED-AND-CLOSED.md §2](DISMISSED-AND-CLOSED.md#2-مكررة-عبر-الـ-loops-cross-loop-duplicates) |
| **نشطة (`ACTIVE`) — مرفوضة / محمية / قرار المالك** | **23** | 13 أصلية + 9 من إعادة التشغيل + `3dddafb8` (إسقاط `PR-17.3`) | [DISMISSED-AND-CLOSED.md §3](DISMISSED-AND-CLOSED.md#3-مرفوضة--خارج-النطاق--مناطق-محمية) |
| **نشطة (`ACTIVE`) — مقبولة وموزعة على المراحل 11–18** | **149** | 119 أصلية − `3dddafb8` + 31 جديدة من إعادة التشغيل | الجدول بالأسفل |

`2 + 24 + 23 + 149 = 198` نشطة، و`198 + 25 = 223`.

الحلقات الثلاث التي طُلبت في 11 ديسمبر **تُبقى** (لم تعد فارغة): `cPeAFnFrr74` (موثوقية، 12 نشطة)، `kQPjUCLgHvY` (عربي/RTL، 10 نشطة)، `MABut_cnVZE` (تواصل/حجوزات/وارد، 5 نشطة). الحذف المقترح الوحيد: `h9EoFec5O9Q` (11 نشطة، كلها إعادة تصميم ديسكتوب 1280px مرفوضة).

---

## 2. إجراءات اليوم صفر (اختيارية — ليست بوابة لـ PR-11.1 … PR-11.4)

تنظيف Stitch ودمج [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) **لا يمنعان** بدء `PR-11.1` حتى `PR-11.4`.

1. **`PR #282` اختياري للمرحلة، وإلزام ترتيب فقط لـ `PR-11.5`:**
   - [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) ما زال مفتوحاً ويمس محرّر صفحات الأدمن. `PR-11.1`–`PR-11.4` لا تنتظره. `PR-11.5` (hotspots في `DocEditor` / `season_preset`) ينتظر دمجه حتى لا يتوازى تحريران على نفس الملفات. بعد الدمج تُغلق `68150e99-b2b4-4bfd-b5ce-89b405f034b0`.
2. **تنظيف Stitch اختياري** بأوامر [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md). لا تحذف `cPeAFnFrr74` ولا `kQPjUCLgHvY` ولا `MABut_cnVZE`.

---

## 3. مسار المراحل المتسلسل (Sequential Phase Pipeline)

```mermaid
flowchart LR
  P11["Phase 11\nCrashes, Contrast and Push\n5 PRs"] --> P12["Phase 12\nWeb Perf and Search\n5 PRs"]
  P12 --> P13["Phase 13\nPublic Visitor UX\n7 PRs"]
  P13 --> P14["Phase 14\nAdmin, RTL, Arabic\n6 PRs"]
  P14 --> P15["Phase 15\nAssistant and Worker\n5 PRs"]
  P15 --> P16["Phase 16\nCustom Content and WCAG\n5 PRs"]
  P16 --> P17["Phase 17\nSecurity, CI, Health\n5 PRs, 17.3 dropped"]
  P17 --> P18["Phase 18 optional\nCompetitor parity\n3 PRs"]
```

أرقام ADR تُسنَد عند دمج كل PR. آخر رقم على `main` هو `ADR-142`.

---

## 4. جدول المراحل الكامل (Phases 11–18 Master Index)

| المرحلة | العنوان والأولوية | عدد الـ PRs | الـ ADR | مسار التنفيذ الغالب | الحالة |
|---|---|---:|---|---|---|
| [**Phase 11**](../phase11/PLAN.md) | **أعطال الإنتاج الحرجة، تباين الألوان، وموثوقية الإشعارات** (`P0/P1`) | 5 | عند الدمج | Lane A (3) + Lane B (2) | Plan-Only (PR packets جاهزة) |
| [**Phase 12**](../phase12/PLAN.md) | **أداء الويب الأساسي، ميزانية الـ Bundle، وسرعة البحث** (`P1`) | 5 | عند الدمج | Lane B (3) + Lane A (2) | Plan-Only (جدول فقط) |
| [**Phase 13**](../phase13/PLAN.md) | **تجربة الزائر العام** (`P1/P2`) | 7 *(6 + Rules)* | عند الدمج | Lane A (4) + Lane B (3) | Plan-Only (جدول فقط) |
| [**Phase 14**](../phase14/PLAN.md) | **استقرار لوحة الإدارة، العربي/RTL، والموبايل** (`P1/P2`) | 6 | عند الدمج | Lane A (5) + Lane B (1) | Plan-Only (جدول فقط) |
| [**Phase 15**](../phase15/PLAN.md) | **دقة المساعد الذكي وWorker** (`P1/P2`) | 5 *(4 + Rules)* | عند الدمج | Lane B (3) + Lane A (2) | Plan-Only (جدول فقط) |
| [**Phase 16**](../phase16/PLAN.md) | **المحتوى المخصص وWCAG 2.2** (`P2`) | 5 | عند الدمج | Lane A (5) | Plan-Only (جدول فقط) |
| [**Phase 17**](../phase17/PLAN.md) | **التحصين الأمني، CI، وصحة الكود** (`P2/P3`) | 5 نشطة (`PR-17.3` مُسقَط) | عند الدمج | Lane B (3) + Lane A (2) | Plan-Only (جدول فقط) |
| [**Phase 18**](../phase18/PLAN.md) | **توسّع اختياري (`/live`, `/news`, media embed)** | 3 | عند الدمج | بوابة قرار المالك | Plan-Only (Optional، جدول فقط) |

**Lane A تبقى كما قرر المالك:** Stitch Loop ينفّذ عبر `CREATE_ASSETS` ونحن نراجع. لا تُضعَّف. انظر [STITCH-LOOP-EXECUTION-GUIDE.md](STITCH-LOOP-EXECUTION-GUIDE.md).

---

## 5. الأدلة المرجعية المصاحبة (Companion Guides)

| الملف | الغرض |
|---|---|
| [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md) | الإغلاق والرفض وخريطة الـ 48 insight الجديدة، مع أوامر `stitch` |
| [UI-CANVAS-GALLERY.md](UI-CANVAS-GALLERY.md) | كتالوج الـ 38 insight ذات النماذج البصرية (`R1` / `R2` / الرفض) |
| [STITCH-LOOP-EXECUTION-GUIDE.md](STITCH-LOOP-EXECUTION-GUIDE.md) | Lane A ينفذها Stitch ونحن نراجع، مقابل Lane B الحساسة |
