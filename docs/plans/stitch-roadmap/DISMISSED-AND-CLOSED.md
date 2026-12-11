# سجل الإغلاق والتنظيف (Dismissed, Duplicate, Already-Shipped & Rejected Ledger)

> **الغرض:** تصفية Stitch Loop من الـ Insights المكررة أو المنفذة بالفعل أو المخالفة لقواعد المشروع قبل تشغيل `CREATE_ASSETS` حتى لا تُهدر التوكنز أو تُفتح PRs متعارضة.
> **ملاحظة:** لم يتم تنفيذ أي أمر تعديل على Stitch تلقائياً — أوامر الـ CLI بالأسفل جاهزة ليُشغّلها المالك بعد المراجعة.

---

## 1. منفذة بالفعل على `origin/main` أو مفتوحة في `PR #282`

خمسة من الصفوف الأولى صارت `RESOLVED` في Stitch (لقطة 11 ديسمبر 2026) ولا تُمرَّر إلى `stitch dismiss`. النشط للإغلاق: `9a813370` الآن، و`68150e99` بعد دمج `#282` فقط. العشرون `RESOLVED` الأخرى من اللقطة السابقة (حلقات الأمان والتميز وتصفح القطمارس) مغلقة أصلًا وليست في المراحل 11–18. المجموع `RESOLVED` = 25.

| Insight ID | Loop | العنوان | المرجع على `origin/main` / GitHub | الإجراء |
|---|---|---|---|---|
| `278bff9b-f627-4a84-9d8f-3062abf3d4a0` | `5Y60Zn8kT5c` | Admin screens expose raw errors without retry | نُفّذ في `PR #273` (`bd8c825`, `ADR-137`) | Already `RESOLVED` |
| `62415515-783d-4ef5-97eb-67e6bbbf264e` | `jOZPZAuKvRs` | Binary season mode breaks shifted Coptic fasts | نُفّذ في Phase 10 `PR #283` + `PR #285` (`ADR-140`) | Already `RESOLVED` |
| `c8ddf0fe-21f8-4a26-b3b2-b3e624257b96` | `jOZPZAuKvRs` | Admin schedule preview diverges from public visitor views | نُفّذ في Phase 10 `PR #288` (`ADR-142`) · روابط Canvas للأرشيف: [R1](https://stitch.google.com/projects/15527004824259351004?node-id=b35b4b0a3965425fa64825128d0636ee) · [R2](https://stitch.google.com/projects/15527004824259351004?node-id=f94a8b9077284e959130772b02d957a3) · *(المتبقي الصغير في GitHub `#289` مضمّن في `PR-11.5`)* | Already `RESOLVED` |
| `c93cddeb-48b4-4eb6-9f4f-a2d12b0d2d6f` | `jOZPZAuKvRs` | Season presets activate early and restore incompletely | نُفّذ في Phase 10 `PR #286` + `PR #287` (`ADR-141`) | Already `RESOLVED` |
| `d74415da-c022-480c-ac30-0aa2fc54f4f3` | `jOZPZAuKvRs` | Cairo DST and overnight vigils break seasonal schedules | نُفّذ في Phase 10 `PR #284` (`ADR-139`) | Already `RESOLVED` |
| `68150e99-b2b4-4bfd-b5ce-89b405f034b0` | `Pku-KbhE_B4` | Custom page blocks mishandle links and hidden fields | مفتوح وجاهز للدمج في [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) | Dismiss بعد دمج `#282` |
| `9a813370-8abb-4c67-9da6-9c74d3cfb50b` | `5Y60Zn8kT5c` | Mobile search flashes empty results and unsorted liturgies | الـ skeleton/ErrorState نُفّذ في `PR #276` (`a5087f8`)؛ المتبقي (ترتيب أيام الأسبوع وdeep links) نُقل لـ `PR-12.4` مع `dd0211db` | Dismiss (دمج في `dd0211db`) |

---

## 2. مكررة عبر الـ Loops (Cross-Loop Duplicates — 24 Insights)

| Insight المكرر (تُغلق) | Loop | الأصل المُعتمد (يبقى) | المرحلة / PR المستهدفة | ملاحظات الدمج |
|---|---|---|---|---|
| `91acb3c1-f85c-47f8-9874-ef8cd5c238b5` | `_-CnJ_WYaqs` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` | `Phase 11 / PR-11.1` | نفس عطل `_AppDrawer` عبر `hostContext` |
| `55439060-d0c8-458f-91b5-a72ddfc8a941` | `su8Orm7sTUY` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` | `Phase 11 / PR-11.1` | نفس عطل `_AppDrawer` عبر `hostContext` |
| `b8c9b660-48b9-4843-bbfc-249686b0e577` | `su8Orm7sTUY` | `22e435c1-ca0d-4391-9507-c8f388586638` | `Phase 11 / PR-11.1` | دمج bounded timeout + two-stage retry في نفس الـ PR |
| `61d21d3a-e3de-4718-84f6-24ce875b20e6` | `G8gbndgHyYU` | `7935f75c-7c0a-4dba-8808-c63dadea3033` | `Phase 11 / PR-11.2` | نفس تباين شريط الأدمن |
| `52e78c4b-7e4d-41b3-a225-58991910b858` | `nPSs9mgMSdM` | `7935f75c-7c0a-4dba-8808-c63dadea3033` | `Phase 11 / PR-11.2` | نفس تباين أزرار Save/Preview في `DocEditor` |
| `eb839112-bbf0-4f9e-9b90-940082f0be5f` | `5Y60Zn8kT5c` | `b63c9a2d-42b0-4901-8914-6e7a83815942` | `Phase 11 / PR-11.4` | نفس بوابة صلاحية الإشعارات للتذكيرات |
| `7146ca05-cf0f-4f59-a8f4-856c8c865044` | `5Y60Zn8kT5c` | `f3274eb1-1322-4bed-a6a7-92db87d5530f` | `Phase 11 / PR-11.4` | نفس نصوص صفحة الإشعارات وتجربة التذكيرات |
| `b64617e6-5b15-457d-adff-0d8b8583b122` | `2XEOJeEhyw8` | `2a75dde2-91f7-401d-89de-e1cbff9ab12f` | `Phase 12 / PR-12.1` | نفس تقليص وتأجيل حزمة Sentry |
| `63e79402-ab7b-45fc-86c5-ca46d7889759` | `su8Orm7sTUY` | `2a75dde2-91f7-401d-89de-e1cbff9ab12f` | `Phase 12 / PR-12.1` | نفس تقليص الـ bundle وإصلاح تسريبات الاستيراد |
| `25cd53ca-72bd-4a29-9f4b-029c183a8671` | `su8Orm7sTUY` | `439065ca-d977-425b-8b4c-de61343d406b` | `Phase 13 / PR-13.1` | نفس تخزين القراءات والـ prefetch دون انتظار |
| `3d723e00-0437-47fc-83f1-bbfb35920eb8` | `su8Orm7sTUY` | `666b5296-a39f-4870-a06f-042a0d7d756f` | `Phase 13 / PR-13.3` | نفس إزاحة أزرار الـ Hero بسبب تأخر آية اليوم |
| `bef3cb5e-8ad5-4ce8-8c4b-d0db6b9d6761` | `_-CnJ_WYaqs` | `dfb18eb2-bf8c-4796-8d3a-593c8d1f7b47` | `Phase 11 / PR-11.1` | نفس حماية الحجوزات من التحديث الجماعي الخاطئ (نُقل من `PR-14.2`) |
| `a3c5aa0b-f30d-4727-8a5f-46a67c716016` | `5Y60Zn8kT5c` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` | `Phase 11 / PR-11.1` | إعادة تشغيل: نفس عطل درج الموبايل |
| `e1c73f2e-9f77-4591-9992-3655173d2852` | `cPeAFnFrr74` | `6beb8241-5773-461d-a1f0-7dbeb6d1b0cc` | `Phase 11 / PR-11.1` | إعادة تشغيل: `pop` ثم `context.go` على سياق الدرج |
| `838fad33-8ea2-449b-b8de-6e8c2dd379aa` | `MABut_cnVZE` | `673da120-dc89-40cc-874b-a43ae6aeb861` | `Phase 11 / PR-11.1` | إعادة تشغيل: honeypot داخل `AutofillGroup` |
| `2d83be02-5788-4d27-83be-5c6016386cf6` | `MABut_cnVZE` | `dfb18eb2-bf8c-4796-8d3a-593c8d1f7b47` | `Phase 11 / PR-11.1` | إعادة تشغيل: حالات حجز القاعة في الوارد |
| `f0460c2f-a43e-4e94-8dc2-c1bf1480d863` | `_-CnJ_WYaqs` | `b63c9a2d-42b0-4901-8914-6e7a83815942` | `Phase 11 / PR-11.4` | إعادة تشغيل: شارة تذكير ذهبية بلا صلاحية |
| `719b0610-2d51-4095-9443-19361f09c744` | `cPeAFnFrr74` | `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` | `Phase 15 / PR-15.1` | إعادة تشغيل: المساعد يخفي انقطاع الشبكة و503 |
| `456e8a13-1b7a-45e0-9791-fde713c28be5` | `cPeAFnFrr74` | `eb63798a-45ec-4ac0-8d92-d89930da8132` | `Phase 14 / PR-14.1` | إعادة تشغيل: echo فاشل يُظهر تعارضًا كاذبًا |
| `24a90a82-ff30-4651-877b-3460e86daaf2` | `nPSs9mgMSdM` | `6b27bf0b-fa7d-4301-8dcb-6dfeddbdbcfe` | `Phase 14 / PR-14.6` | إعادة تشغيل: قص عند 200% (الفوتر، دليل iOS، تسمية حصة `/ask`) مُدمَج مع فيض العربي |
| `0958e56b-5964-40ed-9c1a-880cdb9ee30b` | `HoDj1bYWuW0` | `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` | `Phase 15 / PR-15.1` | يأخذ معها فكرة fallback النموذج الثانوي · Canvas: [R1](https://stitch.google.com/projects/7595823996774868317?node-id=1f370b612e68473ea4fe8d15f9d7f301) · [R2](https://stitch.google.com/projects/7595823996774868317?node-id=90c16315a771470ba0ae09c787b66270) |
| `1d516194-b44d-4fd7-ab45-f3595e5cc2a6` | `su8Orm7sTUY` | `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` | `Phase 15 / PR-15.1` | نفس حماية المساعد عند انقطاع الشبكة أو قفل App Check |
| `169ecef4-b494-4ed1-a021-3bf4d075f077` | `jOZPZAuKvRs` | `924444e9-5eb6-431f-bf11-3ed50b901145` | `Phase 15 / PR-15.3` | نفس تزويد Worker الأندرويد بجداول المواسم والأسماء |

*(ملاحظة: في `Loop 04` و`Loop 19`، المجموع مع `9a813370` و`68150e99` يغطي كل التكرارات بدقة.)*

---

## 3. مرفوضة / خارج النطاق / مناطق محمية (23 Insights)

### أ. مناطق محمية (Protected Areas — `.agents/rules/project-rules.md`)
- **`c698783f-b7b6-4c96-a154-fbb076f08aaa`** (`Unseeded donations page UX vs St. Athanasius`, Loop 16): يمس منطقة **«التبرعات»** المحمية ويطلب إضافة بذور/اكتشاف للتبرعات.
  - Canvas للأرشيف فقط: [R1](https://stitch.google.com/projects/16956864136413848180?node-id=2c6a482d1f2b48f991fb151566898d2d)

### ب. تضخم CMS خارج هدف البوابة (`AGENTS.md`: light public directory, NOT a church management system)
- **`49e4b082-5d32-44a6-aa4a-f8cbeccfecd5`** (`Missing custom registration forms vs St. Athanasius`, Loop 16): منشئ استمارات ومجموعة `form_submissions` كاملة — تضخم CMS خارج نطاق البوابة.
  - Canvas للأرشيف: [R1](https://stitch.google.com/projects/6553464731590776828?node-id=780f0318c9f94841a53aa70f2e92617e) · [R2](https://stitch.google.com/projects/6553464731590776828?node-id=a69ac56b180e4ca1b27b6fc9fd45a8ed)
- **`517c29c9-e0fa-4339-a6a4-9ea5bd6a7599`** (`Missing admin audit log vs St. Athanasius`, Loop 16): نظام `audit_logs` مركزي وتوسيع `admin_revisions` — عبء كتابة/قراءة على Spark Plan وخارج بساطة البوابة.
  - Canvas للأرشيف: [R1](https://stitch.google.com/projects/10171924286097697848?node-id=617b71d5c5cd423db7363742d2348fcd) · [R2](https://stitch.google.com/projects/10171924286097697848?node-id=2a8256b4abb343599f306381d722a668)

### ج. نماذج Loop `h9EoFec5O9Q` المبالغ فيها (1280px Desktop-Only Rewrites — 11 Insights)
كلها تعيد تصميم الصفحات الأساسية بمنطق ديسكتوب 1280px (Dials, Looms, Matrices) يتعارض مع هوية **Golden Hour** المحافظة، ومع قيود **320px RTL** على الموبايل وسقف الـ **Gzip `<= 1,162,000 B`**:
- **`06643266-5216-4d3f-b725-c94414c5f7fa`** (`Daily readings use passive scrolling and modals`) · [R1](https://stitch.google.com/projects/17878797890993132066?node-id=a3c66bedd8e34d6ba469ce20df184b2a) · [R2](https://stitch.google.com/projects/17878797890993132066?node-id=ebed78346792432aa32098a183bf7e25)
- **`277cf2ac-0d6a-41dc-9cf6-8ffb882e60b0`** (`Home stacks passive cards without spatial control`) · [R1](https://stitch.google.com/projects/7693467249070307291?node-id=a8762154f9fd42fcbdb9d5c520b83041) · [R2](https://stitch.google.com/projects/7693467249070307291?node-id=7c9af9910d1142fa997a5d253dbcbc78)
- **`76eb75da-dc0a-41b8-8d78-a92eea47f2e0`** (`Admin season preview uses modal date picker`) · [R1](https://stitch.google.com/projects/14429253972160799127?node-id=67c78ba900de4096b6247af9bfdf9fa3) · [R2](https://stitch.google.com/projects/14429253972160799127?node-id=4a983b1dccde4138b93c6ac1df242fbc)
- **`c1a1a9ec-234d-4654-9579-31b79f43b0b3`** (`Mass schedule locks visitors in static cards`) · [R1](https://stitch.google.com/projects/17106451648973026249?node-id=d0678a07373140d5866af31f0c273628) · [R2](https://stitch.google.com/projects/17106451648973026249?node-id=afdd42529af24b539c3907610382a729)
- **`f43c207c-5594-446b-b6c7-def38a09db56`** (`Education schedule flattens stages into passive rows`) · [R1](https://stitch.google.com/projects/11920023661062004571?node-id=b282b99c9b7e43eda06fb3b5c733b843) · [R2](https://stitch.google.com/projects/11920023661062004571?node-id=7cf18d6694ae43348704c2abfdeba1f1)
- **`febf28a6-c940-4788-94b2-3e7ce1c9604d`** (`Parish chronicle isolates history in static prose`) · [R1](https://stitch.google.com/projects/4080144651742135178?node-id=80e9e343db2a4c94bef2a46321eb606a) · [R2](https://stitch.google.com/projects/4080144651742135178?node-id=5a8f81cd63c54b0cac5da495e4199c87)
- **`d9439103-c6f3-4bd7-8433-46fbc55d417e`** (`Activities directory flattens ministries into static cards`) — نفس فئة التلاعب المباشر على 1280px
- **`d1de5925-626d-4e5f-b6e9-df50fbd978e6`** (`Assistant hides parish grounding in bare chat`) — لوحة موضوعات بدل الدردشة الحالية
- **`fc1c9dfc-e22a-427b-9124-83e11278290c`** (`Contact booking detaches date from liturgical calendar`) — سطح ديسكتوب يدمج الخريطة والحجز والتقويم
- **`13760056-c1e9-4812-8f87-5f4aa7bf1b9c`** (`Notifications isolate quiet hours in modal pickers`) — إعادة رسم هادئة الساعة كسطح واحد
- **`61d80743-9197-4166-944a-7bebe187443f`** (`Public services reduces facilities to passive cards`) — شبكة تفاعلية لخدمات بلا مواعيد مزروعة

### د. تحسينات CI/أدوات منخفضة العائد أو مزعجة (4 Insights)
- **`41df5b64-49e3-4da5-b139-1ae4b26785b5`** (`CI omits Dart formatting checks`): إعادة تنسيق 344 ملف Dart يسبب ضوضاء ضخمة في الـ Git history.
- **`9c2297e6-2d51-41d3-b674-374dbb1d28d6`** (`Repository has no automated pre-commit hooks`): غير عملي لبيئة الوكلاء على ويندوز + CI يتحقق بالفعل.
- **`9d9c8205-2e68-4d08-9b45-1e768db08552`** (`JavaScript and Python files lack static linting`): تثبيت Biome + Ruff يبطئ CI دون حاجة فعلية مع اختبارات `node --test` و`unittest` القائمة.
- **`38d83dcb-d80e-4a14-96f5-88380853f56b`** (`Release workflows omit checksums and build provenance`): تعقيد زائد في `android.yml` حالياً.

### هـ. تكافؤ منافسين خارج نطاق البوابة أو ضد قرار محتوى قائم (4 Insights، Loop `mViKaBUU1Uo`)
- **`9528159b-66db-4989-9d21-53d0b31c43db`** (`Missing online Bible reader`): قارئ كتاب مقدّس كامل — خارج دليل عام خفيف.
- **`1337facf-e8a8-43cd-9cbb-f4560c7e5686`** (`Missing parish media library`): مكتبة عظات/ترانيم/ألبومات. بلوك الوسائط الاختياري يبقى في `PR-18.3` فقط إذا وافق المالك، بلا كتالوج جديد.
- **`b17e487c-438c-49a5-94fc-8b1acfe85ffe`** (`Missing admin inbox export`): تصدير Excel للوارد — عبء إدارة بلا طلب من المكتب.
- **`02c5cba9-ba0a-42f9-b14a-fffa306ee717`** (`Missing English Katameros text`): النص الإنجليزي للقراءات مراجع فقط (قرار Phase 2). لا نجلب نصًا إنجليزيًا كاملًا.

### و. قرار المالك — لا نشر آلي للـ Worker (1 Insight)
- **`3dddafb8-e6d6-4436-9cae-ad6249b2140f`** (`PR-17.3` مُسقَط): نشر Cloudflare Worker يبقى `npx wrangler deploy` يدويًا من المالك. لا `CLOUDFLARE_API_TOKEN` ولا auto-deploy في CI.

---

## 4. Loops تُحذف للتنظيف (1 Loop)

- **تُبقى (أنتجت insights):** `cPeAFnFrr74` (12)، `kQPjUCLgHvY` (10)، `MABut_cnVZE` (5). لا أوامر حذف لها.
- **Loop ديسكتوب-فقط مرفوض:** `h9EoFec5O9Q` (11 نشطة، كلها في §3 ج).

---

## 5. أوامر CLI الجاهزة للتنفيذ اليدوي بواسطة المالك (Owner-Run Only)

```bash
# 1) إغلاق النشط فقط. الخمسة RESOLVED (278bff9b 62415515 c8ddf0fe c93cddeb d74415da) ليست هنا.
stitch dismiss insights \
  9a813370-8abb-4c67-9da6-9c74d3cfb50b \
  91acb3c1-f85c-47f8-9874-ef8cd5c238b5 \
  55439060-d0c8-458f-91b5-a72ddfc8a941 \
  b8c9b660-48b9-4843-bbfc-249686b0e577 \
  61d21d3a-e3de-4718-84f6-24ce875b20e6 \
  52e78c4b-7e4d-41b3-a225-58991910b858 \
  eb839112-bbf0-4f9e-9b90-940082f0be5f \
  7146ca05-cf0f-4f59-a8f4-856c8c865044 \
  b64617e6-5b15-457d-adff-0d8b8583b122 \
  63e79402-ab7b-45fc-86c5-ca46d7889759 \
  25cd53ca-72bd-4a29-9f4b-029c183a8671 \
  3d723e00-0437-47fc-83f1-bbfb35920eb8 \
  bef3cb5e-8ad5-4ce8-8c4b-d0db6b9d6761 \
  0958e56b-5964-40ed-9c1a-880cdb9ee30b \
  1d516194-b44d-4fd7-ab45-f3595e5cc2a6 \
  169ecef4-b494-4ed1-a021-3bf4d075f077 \
  c698783f-b7b6-4c96-a154-fbb076f08aaa \
  49e4b082-5d32-44a6-aa4a-f8cbeccfecd5 \
  517c29c9-e0fa-4339-a6a4-9ea5bd6a7599 \
  06643266-5216-4d3f-b725-c94414c5f7fa \
  277cf2ac-0d6a-41dc-9cf6-8ffb882e60b0 \
  76eb75da-dc0a-41b8-8d78-a92eea47f2e0 \
  c1a1a9ec-234d-4654-9579-31b79f43b0b3 \
  f43c207c-5594-446b-b6c7-def38a09db56 \
  febf28a6-c940-4788-94b2-3e7ce1c9604d \
  41df5b64-49e3-4da5-b139-1ae4b26785b5 \
  9c2297e6-2d51-41d3-b674-374dbb1d28d6 \
  9d9c8205-2e68-4d08-9b45-1e768db08552 \
  38d83dcb-d80e-4a14-96f5-88380853f56b \
  a3c5aa0b-f30d-4727-8a5f-46a67c716016 \
  e1c73f2e-9f77-4591-9992-3655173d2852 \
  838fad33-8ea2-449b-b8de-6e8c2dd379aa \
  2d83be02-5788-4d27-83be-5c6016386cf6 \
  f0460c2f-a43e-4e94-8dc2-c1bf1480d863 \
  719b0610-2d51-4095-9443-19361f09c744 \
  456e8a13-1b7a-45e0-9791-fde713c28be5 \
  24a90a82-ff30-4651-877b-3460e86daaf2 \
  d9439103-c6f3-4bd7-8433-46fbc55d417e \
  d1de5925-626d-4e5f-b6e9-df50fbd978e6 \
  fc1c9dfc-e22a-427b-9124-83e11278290c \
  13760056-c1e9-4812-8f87-5f4aa7bf1b9c \
  61d80743-9197-4166-944a-7bebe187443f \
  9528159b-66db-4989-9d21-53d0b31c43db \
  1337facf-e8a8-43cd-9cbb-f4560c7e5686 \
  b17e487c-438c-49a5-94fc-8b1acfe85ffe \
  02c5cba9-ba0a-42f9-b14a-fffa306ee717 \
  3dddafb8-e6d6-4436-9cae-ad6249b2140f \
  -w fe2eaa38-1637-4843-928d-1f3019465e99

# (بعد دمج PR #282 فقط):
stitch dismiss insights 68150e99-b2b4-4bfd-b5ce-89b405f034b0 -w fe2eaa38-1637-4843-928d-1f3019465e99

# 2) حذف Loop الديسكتوب المرفوض فقط. لا تحذف cPeAFnFrr74 ولا kQPjUCLgHvY ولا MABut_cnVZE.
stitch delete loop --id h9EoFec5O9Q -w fe2eaa38-1637-4843-928d-1f3019465e99

# 3) إعادة بناء الويكي المحلي بعد التنظيف
stitch wiki clean && stitch wiki generate -w fe2eaa38-1637-4843-928d-1f3019465e99
```

---

## 6. دلتا إعادة التشغيل (48 ACTIVE جديدة — 11 ديسمبر 2026)

لقطة `stitch find insights --limit 1000 -w fe2eaa38-1637-4843-928d-1f3019465e99`: 223 = 175 السابقة + 48. كلها `ACTIVE`. خريطة كل معرّف:

| Insight | Loop | المصير |
|---|---|---|
| `a3c5aa0b` `e1c73f2e` `838fad33` | drawer / honeypot | مكرر → `PR-11.1` |
| `2d83be02` | `MABut_cnVZE` | مكرر لـ `dfb18eb2` → `PR-11.1` (نُقل من `PR-14.2`) |
| `b86903ae` | `cPeAFnFrr74` | جديد → `PR-11.1` (مواقع `web_push.loadLibrary`) |
| `b910d987` | `nPSs9mgMSdM` | جديد → `PR-11.2` (تباين أزرار التحديث وسبينر الإرسال) |
| `845167cc` `0c6bbc15` | Worker / inbox | جديد → `PR-11.3` |
| `f0460c2f` | `_-CnJ_WYaqs` | مكرر → `PR-11.4` |
| `5cdeea5b` | `lX5UrfGy1MI` | جديد → `PR-11.5` (مسودات الموسم + المحذوف) |
| `6059fa19` `c13e25dc` | `cPeAFnFrr74` | جديد → `PR-12.1` |
| `c1077aca` `e78e2375` | PWA / Spark | جديد → `PR-12.2` |
| `b39b93ea` | `lX5UrfGy1MI` | جديد، مُجمَّع مع `a9b5a96c` → `PR-12.4` |
| `44f2b997` | `cPeAFnFrr74` | جديد → `PR-13.3` |
| `10c3cf25` `e1fae7a4` `c261845e` `b5977649` | تواصل | جديد → `PR-13.4b` |
| `22c373b8` | `lX5UrfGy1MI` | جديد → `PR-13.5` |
| `456e8a13` | `cPeAFnFrr74` | مكرر → `PR-14.1` |
| `9e0f85c9` | `nPSs9mgMSdM` | جديد → `PR-14.5` |
| `f90d7a71` `6b27bf0b` `552073e2` `1001964e` `e4819b67` `97298abb` `165d93b0` `a37396f5` `5bd373e7` `b4b7e7b4` | `kQPjUCLgHvY` | جديد → `PR-14.6` |
| `24a90a82` | `nPSs9mgMSdM` | مكرر/مُجمَّع مع `6b27bf0b` → `PR-14.6` |
| `719b0610` | `cPeAFnFrr74` | مكرر → `PR-15.1` |
| `f6191b7a` `aa91636b` | `cPeAFnFrr74` | جديد → `PR-15.3` |
| `b1090da4` | `nPSs9mgMSdM` | جديد → `PR-16.3` |
| `02e49742` | `nPSs9mgMSdM` | جديد → `PR-16.4a` |
| `d9439103` `d1de5925` `fc1c9dfc` `13760056` `61d80743` | `h9EoFec5O9Q` | مرفوض §3 ج |
| `02c5cba9` `b17e487c` `9528159b` `1337facf` | `mViKaBUU1Uo` | مرفوض §3 هـ |

`8` مكررة + `9` مرفوضة + `31` مخططة = `48`.
