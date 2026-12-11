# خريطة طريق Stitch Loop الكاملة — بوّابة الكنيسة (`maximos-domadios-church`)

> **Workspace:** `maximos-domadios-church` (`fe2eaa38-1637-4843-928d-1f3019465e99`) · **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR: `ADR-142`; Phase 10 `#283`–`#288` merged)
> **Status:** **Plan-Only — التقسيمة جاهزة للمراجعة والقرار (لم يُفتح أي فرع أو PR، ولم يُعدَّل أي كود).**
> **Next Sequential Phase:** **Phase 11** (`ADR-143` onward).

---

## 1. ملخص الفرز الشامل (Triage Summary — 19 Loops / 175 Insights)

| التصنيف (Category) | العدد | المصير (Action) | المرجع |
|---|---:|---|---|
| **إجمالي الـ Insights في Stitch Loop** | **175** | عبر **19 Loop** و**307 Solutions** (منها **38 Insight** نشط له نماذج Stitch Canvas) | [catalog](DISMISSED-AND-CLOSED.md) |
| محلوّلة مسبقاً في Stitch (`RESOLVED`) | **20** | مغلقة بالفعل في Stitch (`Loop 06` ×9، `Loop 14` ×10، `Loop 16` ×1) | — |
| **نشطة (`ACTIVE`) — تم تنفيذها على `main` أو مفتوحة في `PR #282`** | **7** | تُغلق (`dismiss`) فوراً (وبالنسبة لـ `68150e99` بعد دمج `PR #282`) | [DISMISSED-AND-CLOSED.md §1](DISMISSED-AND-CLOSED.md#1-منفذة-بالفعل-على-originmain-أو-مفتوحة-في-pr-282-7-insights) |
| **نشطة (`ACTIVE`) — مكررة عبر Loops مختلفة** | **16** | تُدمج مع الأصل وتُغلق (`dismiss`) لمنع التضارب وتوفير التوكنز | [DISMISSED-AND-CLOSED.md §2](DISMISSED-AND-CLOSED.md#2-مكررة-عبر-الـ-loops-cross-loop-duplicates--16-insights) |
| **نشطة (`ACTIVE`) — مرفوضة / محمية / خارج النطاق** | **13** | تُغلق (`dismiss`): منطقة محمية («التبرعات»)، تضخم CMS، Loop 10 ديسكتوب فقط، CI منخفض العائد | [DISMISSED-AND-CLOSED.md §3](DISMISSED-AND-CLOSED.md#3-مرفوضة--خارج-النطاق--مناطق-محمية-13-insights) |
| **نشطة (`ACTIVE`) — مقبولة وموزعة على المراحل 11–18** | **119** | موزعة على **7 مراحل أساسية (Phases 11–17)** + **مرحلة اختيارية (Phase 18)** | الجدول بالأسفل |

---

## 2. إجراءات اليوم صفر قبل بدء Phase 11 (Day-0 Pre-Execution Actions)

1. **مراجعة ودمج `PR #282` المفتوح حالياً:**
   - [`PR #282`: `fix(admin): split image block HTTPS URL input and clear hidden sub-fields`](https://github.com/Kerollosmm/church-portal/pull/282) — كل فحوصات CI وCodeScene وSonarCloud خضراء. بعد دمجه نغلق الـ insight `68150e99-b2b4-4bfd-b5ce-89b405f034b0`.
2. **تنظيف Stitch Loop Workspace (باستخدام أوامر [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md)):**
   - إغلاق الـ 7 insights المنفذة + الـ 16 المكررة + الـ 13 المرفوضة، وحذف الـ 4 Loops الفارغة/المرفوضة (`cPeAFnFrr74`, `kQPjUCLgHvY`, `MABut_cnVZE`, `h9EoFec5O9Q`) حتى لا يضيع Stitch Loop أي quota أو يفتح PRs مكررة/مرفوضة.

---

## 3. مسار المراحل المتسلسل (Sequential Phase Pipeline)

```mermaid
flowchart LR
  D0["Day-0\nMerge PR #282 + Dismiss 36 Noise Insights"] --> P11["Phase 11\nCrashes, Contrast & Push\n(5 PRs | ADR-143..147)"]
  P11 --> P12["Phase 12\nWeb Perf, Bundle & Search\n(5 PRs | ADR-148..152)"]
  P12 --> P13["Phase 13\nPublic Visitor UX & Mobile\n(7 PRs | ADR-153..158)"]
  P13 --> P14["Phase 14\nAdmin Stability & RTL\n(5 PRs | ADR-159..163)"]
  P14 --> P15["Phase 15\nAI Assistant & Worker\n(5 PRs | ADR-164..167)"]
  P15 --> P16["Phase 16\nCustom Content & WCAG 2.2\n(5 PRs | ADR-168..172)"]
  P16 --> P17["Phase 17\nSecurity, CI/CD & Code Health\n(6 PRs | ADR-173..178)"]
  P17 --> P18["Phase 18 (Optional)\nCompetitor Parity (/live, /news, media)\n(3 PRs | ADR-179..181)"]
```

---

## 4. جدول المراحل الكامل (Phases 11–18 Master Index)

| المرحلة | العنوان والأولوية | عدد الـ PRs | الـ ADRs المحجوزة | مسار التنفيذ الغالب | الحالة |
|---|---|---:|---|---|---|
| [**Phase 11**](../phase11/PLAN.md) | **أعطال الإنتاج الحرجة، تباين الألوان، وموثوقية الإشعارات** (`P0/P1`) | 5 PRs | `ADR-143` – `ADR-147` | Lane A (3) + Lane B (2) | Plan-Only (PR packets جاهزة) |
| [**Phase 12**](../phase12/PLAN.md) | **أداء الويب الأساسي، ميزانية الـ Bundle، وسرعة البحث** (`P1`) | 5 PRs | `ADR-148` – `ADR-152` | Lane B (3) + Lane A (2) | Plan-Only |
| [**Phase 13**](../phase13/PLAN.md) | **تجربة الزائر العام: القراءات، الجداول، الرئيسية، التربية، والموبايل** (`P1/P2`) | 7 PRs *(6 + Rules)* | `ADR-153` – `ADR-158` | Lane A (4) + Lane B (3) | Plan-Only |
| [**Phase 14**](../phase14/PLAN.md) | **استقرار لوحة الإدارة، أمان الإجراءات، وتجربة RTL على الموبايل** (`P1/P2`) | 5 PRs | `ADR-159` – `ADR-163` | Lane A (4) + Lane B (1) | Plan-Only |
| [**Phase 15**](../phase15/PLAN.md) | **دقة المساعد الذكي، تكافؤ أندرويد، واستعادة الأخطاء** (`P1/P2`) | 5 PRs *(4 + Rules)* | `ADR-164` – `ADR-167` | Lane B (3) + Lane A (2) | Plan-Only |
| [**Phase 16**](../phase16/PLAN.md) | **منشئ المحتوى المخصص والامتثال الكامل لـ WCAG 2.2 واللمسات البصرية** (`P2`) | 5 PRs | `ADR-168` – `ADR-172` | Lane A (5) | Plan-Only |
| [**Phase 17**](../phase17/PLAN.md) | **التحصين الأمني، خطوط CI/CD، وتنظيف صحة الكود** (`P2/P3`) | 6 PRs | `ADR-173` – `ADR-178` | Lane B (3) + Lane A (3) | Plan-Only |
| [**Phase 18**](../phase18/PLAN.md) | **توسّع اختياري — تكافؤ المنافسين (`/live`, `/news`, media embeds)** (`Optional`) | 3 PRs | `ADR-179` – `ADR-181` | بوابة قرار المالك (Go/No-Go) | Plan-Only (Optional) |

---

## 5. الأدلة المرجعية المصاحبة (Companion Guides)

| الملف | الغرض |
|---|---|
| [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md) | القائمة الكاملة للـ 36 insight + 4 loops التي يجب إغلاقها/حذفها مع أوامر `stitch` الجاهزة |
| [UI-CANVAS-GALLERY.md](UI-CANVAS-GALLERY.md) | كتالوج الـ 38 insight ذات النماذج البصرية مع روابط Stitch Canvas وقرارنا المستقل (`R1` مقابل `R2` مقابل الرفض) |
| [STITCH-LOOP-EXECUTION-GUIDE.md](STITCH-LOOP-EXECUTION-GUIDE.md) | دليل توفير التوكنز والـ Limit عبر `stitch-loop-dev-workflow` (Lane A ينفذها Stitch ونحن نراجع فقط vs Lane B الحساسة) |
