# المرحلة الثانية عشرة — أداء الويب الأساسي، ميزانية الـ Bundle، وسرعة البحث (Phase 12 — Core Web Performance, Bundle Budget & Search Speed)

> **Baseline:** After Phase 11 (ADR assigned when Phase 11 merges). Latest on `main` today: `ADR-142`.
> **Status:** **Proposed (Plan-Only — Execute after Phase 11).** جدول فقط؛ لا ملفات حزم. لا مجلد `docs/plans/phase10/`.
> **Source:** Stitch Loops `2XEOJeEhyw8`, `5Y60Zn8kT5c`, `su8Orm7sTUY`, `_-CnJ_WYaqs`, `nPSs9mgMSdM`, `cPeAFnFrr74`, `lX5UrfGy1MI`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-12.1`, `12.2`, `12.5` → **Lane B**; `PR-12.3`, `12.4` → **Lane A** | Sentry ADR-034, HTML boot/shim, and Worker/Firestore scans stay human-gated |
| Home Boot (`543d86a1`) | **R3/R1 Hybrid** (lazy slivers + bounded streams, NO denormalized manifest) | Avoids sync drift and extra Firestore rules |
| Sentry Budget (`2a75dde2`) | أبقِ `beforeSend` وقاطلة `errorReporting` (ADR-034). `ErrorReporting.run` يؤجّل `SentryFlutter.init` أصلًا إلى ما بعد الإطار الأول (+500 ms) في `lib/data/error_reporting.dart` | بوابة CI هي gzip `-9` `<= 1,162,000 B` وليس Brotli. قِس التوفير بـ gzip `-9`. المتبقي: حزمة tracing غير المستخدمة وتسريبات الاستيراد، ورفع رموز `6059fa19` |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P11["Phase 11 Merged"] --> PR1["PR-12.1 Lane B\nSentry bundle, symbols, Hosting cache"]
  PR1 --> PR2["PR-12.2 Lane B\nBoot, lazy Home, Spark reads"]
  PR2 --> PR3["PR-12.3 Lane A\nScoped clock and ScheduleIndex"]
  PR3 --> PR4["PR-12.4 Lane A\nSearchIndex and history"]
  PR4 --> PR5["PR-12.5 Lane B\nAndroid resize and trash mask"]
```

| PR | Lane | Branch | ADR | Stitch Insights | Primary Goal |
|---|---|---|---|---|---|
| `PR-12.1` | Lane B | `perf/defer-sentry-and-bundle-leaks` | at merge | `2a75dde2-91f7-401d-89de-e1cbff9ab12f` *(+ `b64617e6`, `63e79402`)*, `6059fa19-2a05-4f00-916d-d5fb5617b64f`, `c13e25dc-1194-4b91-b0ea-46189720d822` | حزمة tracing والتسريبات. التهيئة مؤجّلة أصلًا. ارفع source maps لأندرويد/الويب (`6059fa19`) ولا تنشر `.map` بـ `no-cache` على Hosting (`c13e25dc`, سقف نقل Spark 360 MB/يوم) |
| `PR-12.2` | Lane B | `perf/line-break-scanner-and-boot` | at merge | `1ee68829-19e6-48f2-a007-ecbe22f9124c`, `83687dee-6fb1-4e1a-95f7-c98b3f024e1f`, `543d86a1-df51-4dfe-b137-8ff510e3e5a8`, `e78e2375-06c3-4e75-990b-28ac70b466f4`, `c1077aca-6723-4a1a-98e5-611f81ccffe0` | ماسح الأسطر وHome الكسول. `e78e2375`: اذكر فرق قراءات Spark (50,000/يوم) لكل زيارة باردة؛ بلا manifest إضافي. `c1077aca`: موجّه تحديث PWA عبر `/version.json` (نصف الـ chunk في `PR-11.1`) |
| `PR-12.3` | Lane A | `perf/scoped-clock-and-schedule-index` | at merge | `2b3b4fff-238b-4e9d-8267-559c31c48fed`, `3097baae-b6c1-41db-a947-69b40046c4e6` | Scoped `nowProvider` + `ScheduleIndex` |
| `PR-12.4` | Lane A | `perf/search-index-quota-and-history` | at merge | `dd0211db-df0f-439d-b83f-0b700a17d72e`, `22712d90-8628-4567-a1f1-ce5578969323`, `a9b5a96c-ee60-4845-8d14-4267d8872bdb` *(+ `9a813370`)*, `b39b93ea-fbe1-49f7-97de-cff00b12d223` | فهرس بحث مبوّب بالميزة. `b39b93ea` مع `a9b5a96c`: `replace` للتاريخ، وربط النتائج، وحقول `ChurchSettings`. لا listener على المجموعة والبحث مطفأ. اذكر فرق القراءات مقابل 50,000/يوم |
| `PR-12.5` | Lane B | `perf/media-sweep-isolate-and-trash` | at merge | `bb55c37d-be22-4bc5-ab93-6e1fd70a3e72`, `766ca013-fb12-460c-847c-efbc02837b44`, `45ce5b36-7d2e-43b7-bc84-7deb83f6119f` | لقطات مراجع الوسائط. تصغير الصورة في isolate على **Android/IO فقط** (`lib/data/image_codec/image_codec_io.dart`). الويب `image_codec_web.dart` يستخدم canvas و`toBlob`؛ عزل Dart لا يعمل هناك. أقنعة الحذف اليومي تبقى تحت `DEFAULT_TRASH_MAX_SUBREQUESTS` |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. أعداد الـ loops من خريطة insight→loop في 11 ديسمبر 2026. `--insight` يقبل معرّفات مفصولة بفاصلة. أمر `generate solutions` هو البدء. أوامر `edit loop` تُشغَّل بعد فتح PR الحزمة فقط، لإرجاع loop رُفعت إلى `CREATE_ASSETS`. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review).

### `PR-12.3`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `2XEOJeEhyw8` (2) — both insights are on this loop.
- **Insights:** `2b3b4fff-238b-4e9d-8267-559c31c48fed`, `3097baae-b6c1-41db-a947-69b40046c4e6`

```bash
stitch generate solutions --insight 2b3b4fff-238b-4e9d-8267-559c31c48fed,3097baae-b6c1-41db-a947-69b40046c4e6 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop 2XEOJeEhyw8 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-12.4`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `_-CnJ_WYaqs` (1), `2XEOJeEhyw8` (1), `su8Orm7sTUY` (2), `5Y60Zn8kT5c` (1), `lX5UrfGy1MI` (2). The map line totals 7 because the plan row repeats `a9b5a96c` and `b39b93ea` in the goal cell. The distinct ids are the five below.
- **Insights:**
  - `dd0211db-df0f-439d-b83f-0b700a17d72e`
  - `22712d90-8628-4567-a1f1-ce5578969323`
  - `a9b5a96c-ee60-4845-8d14-4267d8872bdb`
  - `9a813370-8abb-4c67-9da6-9c74d3cfb50b` (`5Y60Zn8kT5c`; the plan row groups it with `a9b5a96c`)
  - `b39b93ea-fbe1-49f7-97de-cff00b12d223` (`lX5UrfGy1MI`)

```bash
stitch generate solutions --insight dd0211db-df0f-439d-b83f-0b700a17d72e,22712d90-8628-4567-a1f1-ce5578969323,a9b5a96c-ee60-4845-8d14-4267d8872bdb,9a813370-8abb-4c67-9da6-9c74d3cfb50b,b39b93ea-fbe1-49f7-97de-cff00b12d223 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop _-CnJ_WYaqs -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop 2XEOJeEhyw8 -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop su8Orm7sTUY -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop 5Y60Zn8kT5c -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
stitch edit loop lX5UrfGy1MI -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Web Bundle Ceiling:** `<= 1,162,000 B` gzip `-9` (وحدة البوابة، ليست Brotli)، `0` deferred leaks.
- **ADR-034:** `ErrorReporting.capture` و`settings/features.errorReporting` يبقيان. لا تعد تأجيل `SentryFlutter.init`؛ `ErrorReporting.run` يفعله.
- **Spark (`PR-12.2`, `PR-12.4`):** 50,000 قراءة/يوم. الـ PR يذكر فرق القراءات لكل زيارة باردة ولا يضيف مستمعًا يعمل والميزة مطفأة.
- **Workers Free (`PR-12.5`):** أقنعة الحذف تمدّد `DEFAULT_TRASH_MAX_SUBREQUESTS = 35` ولا تتجاوز سقف 50 subrequest. المالك يشغّل `npx wrangler deploy` بعد هذا الجزء فقط.
- **CodeScene & PR Cap:** `<= ~400` non-test lines/PR, `10.0` on new files, zero drops.
