# دليل التشغيل وتوفير التوكنز عبر Stitch Loop (`stitch-loop-dev-workflow`)

> **الهدف:** تقليل استهلاك التوكنز والـ Limit في Antigravity إلى الحد الأدنى: نجعل **Stitch Loop** يولّد الكود ويفتح الـ PRs في المسار الآمن (**Lane A**)، بينما نكتفي نحن بالمراجعة والقرار والدمج عبر `stitch-loop-dev-workflow`، ونحتفظ بالتدخل المحلي (**Lane B**) فقط للمناطق الحساسة.

---

## 1. استراتيجية المسارين (Two-Lane Execution)

### المسار أ — `Lane A` (Stitch Loop ينفّذ عبر `CREATE_ASSETS` ونحن نراجع فقط)
> **قاعدة صارمة — ممنوع ترك Stitch يعمل بمفرده (No Unsupervised Execution):** الحد الأقصى هو `CREATE_ASSETS` على Loop واحد فقط في المرة (يفتح الفرع والـ PR فقط). **ممنوع تماماً `SUBMIT_ASSETS`** وممنوع أي دمج تلقائي، ولا يُمرَّر أي PR للدمج قبل مراجعة الموديل وبوتات المراجعة كاملةً.

يناسب التعديلات المعزولة في Dart / UI / Refactor / Tests التي لا تمس `firestore.rules` أو Cloudflare Workers أو `.github/workflows/`:
1. **تنظيف الـ Workspace اختياري** بأوامر [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md). لا تحذف `cPeAFnFrr74` ولا `kQPjUCLgHvY` ولا `MABut_cnVZE`. التنظيف ليس بوابة لبدء Phase 11.
2. **فعّل `CREATE_ASSETS` على Loop واحد فقط في كل مرة** (أو ولّد حلاً لعنصر محدد):
   ```bash
   # لتشغيل Loop معين بنمط فتح الفروع والـ PRs تلقائياً:
   stitch edit loop <loop-id> -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{\"autonomyLevel\":\"CREATE_ASSETS\"}'
   # أو لتوليد حل لعنصر واحد بعينه:
   stitch generate solutions --insight <insight-id> -w fe2eaa38-1637-4843-928d-1f3019465e99
   ```
3. **طلب مراجعة كل البوتات على كل PR بدون استثناء (`pr-review-loop` + `stitch-loop-orchestrator`):**
   - لأن CodeRabbit يتخطى PRs البوتات تلقائياً (`Bot user detected`)، يجب على كل PR يفتحه Stitch (حتى لو كان صغيراً) أن يحصل إلزامياً على:
     - تعليق `@coderabbitai review` (أو `@coderabbitai full review` مع علامة `stitch-loop:coderabbit-request` إذا كان المسار حساساً أو >400 سطر غير اختبارات).
     - تعليق `@sentry review` (وفق `REVIEW_BOTS="coderabbitai sentry"` في `.agents/workflow.env`).
   - شغّل المتابعة بفاصل لا يقل عن **15 دقيقة** (بدون polling أسرع) وانتظر اكتمال كل فحوصات **CI** و**CodeScene** و**SonarCloud** (كل check run يجب أن يكون `completed` وبنتيجة `success` أو `skipped`).
4. **مراجعة الموديل وراء Stitch + فرز كل تعليقات البوتات (`stitch-loop-pr-review`):**
   - الموديل (`agy` / Antigravity) يقرأ الـ diff الكامل ويفحص **كل تعليق من CodeRabbit وSentry وCodeScene وSonarCloud**.
   - يصنّف كل ملاحظة (`Real` / `Intentional` / `Wrong` / `Out of scope`)، ويصلّح الملاحظات الحقيقية باختبارات على نفس الفرع، ويرد داخل كل thread ويغلقه (`resolveReviewThread`)، ويتحقق من لقطات قبل/بعد (`320 / 400 / 1400 px` RTL/LTR) لأي تغيير UI.
5. **تقرير المالك والدمج (المالك وحده يدمج):**
   - يصدر الموديل تقرير مالك يبدأ بالـ Verdict (`## Verdict: approve to merge` أو `fix first` أو `waiting on screenshots` أو `waiting on checks`) مع أدلة `path:line` وروابط runs بتوقيت UTC.
   - المالك وحده يدمج بعد الموافقة عبر إضافة label `merge-approved` أو تعليق `/approve-merge <head_sha>`.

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

---

## 3. متى نعمل Refine ومتى نعمل Restart للـ Stitch Loop؟

- **Refine (الأصل بعد كل PR أو Phase):**
  - أغلق الـ Insights المنتهية عبر `stitch dismiss insights <id> -w fe2eaa38-1637-4843-928d-1f3019465e99`.
  - أعد توليد الويكي المحلي (`stitch wiki clean && stitch wiki generate -w fe2eaa38-1637-4843-928d-1f3019465e99`) بعد دمج أي Phase لتحديث الـ graph.
  - أبقِ `autonomyLevel` على `CREATE_SUGGESTIONS` لأي Loop انتهيت منه.
- **Restart (للحفاظ على جودة الـ Context وتقليل التوكنز):**
  - بعد إتمام **Phase 11 + Phase 12** (أو بعد كل مرحلتين ثقيلتين)، يكون الكود على `main` قد تغير جوهرياً. بدلاً من إبقاء Loops قديمة مبنية على snapshots متقادمة، يُنصح بـ **Restart** للـ Loop المستهدف (أو رفع كود محدث عبر `stitch upload code` وإعادة إنشاء Loop مركز للمرحلة التالية) حتى تكون مقترحات Stitch دقيقة على أحدث `main` ولا تستهلك محاولات فاشلة في المراجعة.
