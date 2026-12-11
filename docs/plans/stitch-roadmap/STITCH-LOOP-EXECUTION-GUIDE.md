# دليل التشغيل وتوفير التوكنز عبر Stitch Loop (`stitch-loop-dev-workflow`)

> **الهدف:** تقليل استهلاك التوكنز والـ Limit في Antigravity إلى الحد الأدنى: نجعل **Stitch Loop** يولّد الكود ويفتح الـ PRs في المسار الآمن (**Lane A**)، بينما نكتفي نحن بالمراجعة والقرار والدمج عبر `stitch-loop-dev-workflow`، ونحتفظ بالتدخل المحلي (**Lane B**) فقط للمناطق الحساسة.

---

## 1. استراتيجية المسارين (Two-Lane Execution)

### المسار أ — `Lane A` (Stitch يفتح PR الحزمة ونحن نراجع)
> **قاعدة صارمة — ممنوع ترك Stitch يعمل بمفرده (No Unsupervised Execution):** الحد الأقصى هو `CREATE_ASSETS` (يفتح الفرع والـ PR فقط). **ممنوع تماماً `SUBMIT_ASSETS`** وممنوع أي دمج تلقائي، ولا يُمرَّر أي PR للدمج قبل مراجعة الموديل وبوتات المراجعة كاملةً. بعد فتح PR الحزمة الحالية أرجِع أي Loop إلى `CREATE_SUGGESTIONS`.

يناسب التعديلات المعزولة في Dart / UI / Refactor / Tests التي لا تمس `firestore.rules` أو Cloudflare Workers أو `.github/workflows/`.

تنظيف الـ Workspace **اختياري** بأوامر [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md). لا تحذف `cPeAFnFrr74` ولا `kQPjUCLgHvY` ولا `MABut_cnVZE`. التنظيف ليس بوابة لبدء Phase 11.

<a id="start-then-review"></a>

#### تسلسل التشغيل: ابدأ Stitch ثم راجع (Start Stitch → Review after Stitch)

نفّذ الخطوات بالترتيب لكل PR في المسار أ. ترتيب الحزم هو ترتيب الجدول في §2 و`PLAN.md` الخاص بالمرحلة. معرّفات الـ Loop والـ Insight الكاملة وأمر CLI الجاهز موجودان في كتلة **Stitch Start** داخل حزمة Phase 11 (`PR-11.1` / `PR-11.2` / `PR-11.4`) أو في قسم Stitch Start في `PLAN.md` للمراحل 12–18.

1. **اختر الـ PR التالي بترتيب الخطة.** لا تبدأ حزمة لاحقة قبل إغلاق دورة الحزمة الحالية (فتح PR، مراجعة، إرجاع الـ loops).

2. **شغّل Stitch على insights هذه الحزمة فقط.** الـ PR الواحد غالبًا يمتد على عدة loops (مثلًا `PR-11.1` على 6: `_-CnJ_WYaqs` و`su8Orm7sTUY` و`5Y60Zn8kT5c` و`cPeAFnFrr74` و`MABut_cnVZE` و`lX5UrfGy1MI`) بينما الـ loop الواحدة تمتد على عدة PRs ومسار ب. لذلك الأمر المعتمد هو `generate solutions` بعلم `--insight` (يقبل معرّفات مفصولة بفاصلة، بلا مسافات) و`-w` للـ workspace، كما في كتلة Stitch Start لتلك الحزمة:

   ```bash
   stitch generate solutions --insight <insight-id>[,<insight-id>...] -w fe2eaa38-1637-4843-928d-1f3019465e99
   ```

   رفع loop كاملة إلى `CREATE_ASSETS` يفتح عملًا خارج الحزمة. استخدمه فقط إذا لم يكفِ الأمر أعلاه، وعلى loop واحدة في المرة، بهذا الـ JSON الصالح (بلا شرطات مائلة عكسية داخل علامات الاقتباس المفردة):

   ```bash
   stitch edit loop <loop-id> -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_ASSETS"}'
   ```

   إذا فُعّل `CREATE_ASSETS` على loop، **أرجعه فور فتح PR هذه الحزمة** إلى `CREATE_SUGGESTIONS`، وتجاهل أو أغلق أي PR يفتحه Stitch خارج نطاق الحزمة (insights أو ملفات لحزمة أخرى أو لمسار ب):

   ```bash
   stitch edit loop <loop-id> -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
   ```

3. **انتظر حتى ينتج Stitch الـ PR أو الحل.** راقب الـ workspace حتى يظهر PR يغطي insights هذه الحزمة. **البديل إذا لم يفتح Stitch شيئًا، أو انحرف خارج النطاق:** أغلق ذلك الـ PR أو تجاهله، ثم نفّذ الإصلاح في فرع نظيف من `origin/main` باتباع حزمة الـ PR (نفس الملفات والمهام وسقف الحجم). لا تكمّل فرعًا خرج عن الحزمة.

4. **بوابة المراجعة الإلزامية بعد Stitch.** لا دمج قبل اكتمالها:
   - **النطاق:** طابق الـ diff مع حزمة الـ PR: الملفات، المهام، سقف الـ bundle `1,162,000 B` gzip `-9` وبلا تسريب deferred، والـ ADR يُسنَد **عند الدمج** (بلا رقم محجوز في العنوان). أي لمس لـ `firestore.rules` أو Workers أو `.github/workflows/` في مسار أ يُرجَع.
   - **البوتات:** لأن CodeRabbit يتخطى PRs البوتات (`Bot user detected`)، علّق على كل PR يفتحه Stitch بـ `@coderabbitai review` (أو `@coderabbitai full review` مع `stitch-loop:coderabbit-request` إذا كان المسار حساسًا أو أكثر من 400 سطر غير اختبارات) وبـ `@sentry review` (وفق `REVIEW_BOTS="coderabbitai sentry"` في `.agents/workflow.env`).
   - **الفحوصات:** انتظر اكتمال **CI** و**CodeScene** و**SonarCloud**. كل check run يكون `completed` ونتيجته `success` أو `skipped`. المتابعة بفاصل لا يقل عن **15 دقيقة**.
   - **مراجعة الـ diff وكل تعليق:** الموديل يقرأ الـ diff الكامل ويفحص كل تعليق من CodeRabbit وSentry وCodeScene وSonarCloud، ويصنّف كل ملاحظة (`Real` / `Intentional` / `Wrong` / `Out of scope`). الملاحظات الحقيقية تُصلَح باختبارات على نفس الفرع، ويُرد داخل كل thread ويُغلق (`resolveReviewThread`).
   - **لقطات الواجهة:** إذا تغيّر أي UI، التقط قبل/بعد عند `320 / 400 / 1400 px` وRTL/LTR.
   - **الدمج للمالك.** يصدر الموديل تقريرًا يبدأ بالـ Verdict (`## Verdict: approve to merge` أو `fix first` أو `waiting on screenshots` أو `waiting on checks`) مع أدلة `path:line` وروابط runs بتوقيت UTC. اترك الدمج للمالك. لا يُدمج إلا بعد موافقة المالك (`merge-approved` أو `/approve-merge <head_sha>`) وكل البوابات خضراء.

5. **أرجِع أي loop لمستها إلى `CREATE_SUGGESTIONS`** بالأمر في الخطوة 2 إن لم تكن أرجعتها عند الفتح، ثم انتقل إلى الـ PR التالي في ترتيب الخطة. لا تبدأ الحزمة التالية وloop سابقة ما زالت على `CREATE_ASSETS`.

### المسار ب — `Lane B` (تنفيذ محلي محكوم بالبوابات — Human/Local Gated)
لا نتركها لـ `CREATE_ASSETS` لأنها تمس مناطق عالية الخطورة أو بوابات نشر خارجية:
- تعديلات `firestore.rules` (تتطلب قواعد منفصلة + `@coderabbitai full review` + `deploy-rules` أخضر على `main` قبل الكود).
- تعديلات Cloudflare Workers (`tool/push_reminders.js`, `tool/push_queue.js`, `tool/push_daily.js`, `tool/assistant_worker.js`, `tool/readings_syncer.js` — تتطلب `npx wrangler deploy` يدوي من المالك).
- تعديلات `.github/workflows/`, `android/`, `pubspec.yaml`, سقف `check_web_bundle.mjs`, وHotspots حرجة مثل `season_preset.dart` و`doc_editor.dart`.

---

## 2. خريطة المسارين لكل الـ PRs (Phases 11–18)

| المرحلة | Lane A (Stitch يفتح PR + نحن نراجع) | Lane B (محلي / بوابة قواعد / Worker) |
|---|---|---|
| **Phase 11** | `PR-11.1`, `PR-11.2`, `PR-11.4` | `PR-11.3` (Workers), `PR-11.5` (Hotspots + QA `#289`/`#290`) |
| **Phase 12** | `PR-12.3`, `PR-12.4` | `PR-12.1` (Sentry/Bundle), `PR-12.2` (Boot/Shim), `PR-12.5` (Media/Trash Worker) |
| **Phase 13** | `PR-13.2`, `PR-13.3`, `PR-13.4b`, `PR-13.5` | `PR-13.1` (Readings Worker), `PR-13.4a` (Rules), `PR-13.6` (Android Manifest) |
| **Phase 14** | `PR-14.2`, `PR-14.3`, `PR-14.4`, `PR-14.5`, `PR-14.6` | `PR-14.1` (Navigator/Shell + `DocEditor` guards) |
| **Phase 15** | `PR-15.2`, `PR-15.4b` | `PR-15.1` (Worker/KV), `PR-15.3` (Android Worker), `PR-15.4a` (Rules) |
| **Phase 16** | `PR-16.1`, `PR-16.2`, `PR-16.3`, `PR-16.4a`, `PR-16.4b` | — |
| **Phase 17** | `PR-17.5a`, `PR-17.5b` | `PR-17.1` (Push Security), `PR-17.2` (CI), `PR-17.4` (`pubspec.yaml`). `PR-17.3` مُسقَط — `npx wrangler deploy` يبقى يدويًا |
| **Phase 18** | `PR-18.1` (جزئي UI) | `PR-18.2` (Rules), `PR-18.3` (Rules/CSP) — بعد موافقة المالك |

كتل **Stitch Start** (workspace `fe2eaa38-1637-4843-928d-1f3019465e99`، Loop IDs، Insight IDs كاملة، أمر CLI) لحزم المسار أ: [PR-11.1](../phase11/PR-11.1-drawer-context-and-deferred-retry.md#stitch-start)، [PR-11.2](../phase11/PR-11.2-admin-appbar-and-holyweek-contrast.md#stitch-start)، [PR-11.4](../phase11/PR-11.4-honest-reminders-permission-and-notifications.md#stitch-start)، وقسم Stitch Start في `PLAN.md` للمراحل 12–18. التسلسل: [ابدأ Stitch ثم راجع](#start-then-review).

---

## 3. متى نعمل Refine ومتى نعمل Restart للـ Stitch Loop؟

- **Refine (الأصل بعد كل PR أو Phase):**
  - أغلق الـ Insights المنتهية عبر `stitch dismiss insights <id> -w fe2eaa38-1637-4843-928d-1f3019465e99`.
  - أعد توليد الويكي المحلي (`stitch wiki clean && stitch wiki generate -w fe2eaa38-1637-4843-928d-1f3019465e99`) بعد دمج أي Phase لتحديث الـ graph.
  - أبقِ `autonomyLevel` على `CREATE_SUGGESTIONS` بعد كل PR في المسار أ، لا بعد نهاية المرحلة فقط:
    ```bash
    stitch edit loop <loop-id> -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
    ```
- **Restart (للحفاظ على جودة الـ Context وتقليل التوكنز):**
  - بعد إتمام **Phase 11 + Phase 12** (أو بعد كل مرحلتين ثقيلتين)، يكون الكود على `main` قد تغير جوهرياً. بدلاً من إبقاء Loops قديمة مبنية على snapshots متقادمة، يُنصح بـ **Restart** للـ Loop المستهدف (أو رفع كود محدث عبر `stitch upload code` وإعادة إنشاء Loop مركز للمرحلة التالية) حتى تكون مقترحات Stitch دقيقة على أحدث `main` ولا تستهلك محاولات فاشلة في المراجعة.
