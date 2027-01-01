# التشغيل: النشر، إضافة مشرف، البذر الآمن، Sentry، والمشاكل الشائعة

## 1. كيف يتم النشر

النشر **تلقائي** ولا يحتاج أوامر يدوية:

1. فرع جديد من `main` المحدّث (`feat/…`, `fix/…`, `docs/…`).
2. التغيير + الاختبارات + التحقق المحلي قبل الدفع (`flutter analyze`، `flutter test`، `(cd tool/rules_test && npm test)`، `python3 tool/gen_seed.py`، `flutter build web --release --wasm --no-web-resources-cdn --source-maps && python3 tool/fingerprint_web_bundle.py build/web && python3 tool/fingerprint_icon_fonts.py build/web && node tool/check_web_bundle.mjs build/web`) + تحديث `docs/memory-bank/` **و** `documentation/` في نفس الـ PR.
3. فتح PR إلى `main` ← تعليق `@coderabbitai review` للمراجعة الآلية.
4. `ci.yml` (تحليل، اختبارات، بناء، فحص البذور، اختبارات القواعد) و `deploy.yml` (بناء + **قناة معاينة** `pr-<رقم>` لمدة 7
   أيام، ورابطها يُكتب تعليقًا على الـ PR) يجب أن ينجحا.
5. **Squash merge**. الدمج في `main` يشغّل `deploy.yml`: اختبارات القواعد ← نشر قواعد وفهارس Firestore ← نشر Hosting
   (الموقع + موقع التحويل القديم). مهمة البناء تولّد أيضًا `sitemap.xml` من Firestore **قراءة فقط** (PR #30،
   `tool/build_sitemap.sh`)، وعند فشلها تُنشر الخريطة الثابتة دون أن يفشل النشر. بعد حذف ملفات `*.map` تولّد المهمة
   `tool/gen_cf_headers.mjs` ملف `build/web/_headers` ويحذف الملفات غير العامة (`*.map` و`*.test.mjs` و`README.md` و`.last_build_id`) مع الإبقاء على `.well-known/assetlinks.json`، ويفحص ميزانية ملفات Cloudflare
   (`tool/check_cf_asset_budget.mjs`: حتى 20,000 ملف و25 MiB للملف). يجب ألا يوجد `build/web/404.html` حتى تبقى مسارات التطبيق مثل `/admin` ترجع إلى `index.html`؛ في المقابل يكتب السكربت `app/404.html` و`data/404.html` حتى ترجع الملفات الناقصة تحت `/app/*` و`/data/*` بحالة `404` بدلًا من إرجاع `index.html` (`ADR-235`). كما يتحقق `deploy.yml` من أن نسخة `today.json` الاحتياطية JSON صالح يحتوي على `days`، ويعتمد `version.json` على الترتيب: Cloudflare Pages ثم Firebase Hosting ثم أحدث إصدار عام على GitHub Releases (مع التحقق من `schema`/`build`/`apks` وبقاء تنزيل حزم `APK_HOST=firebase` مقصورًا على الاستضافة). إذا وُجد السرّان `CLOUDFLARE_API_TOKEN` و
   `CLOUDFLARE_ACCOUNT_ID` تُنشر نفس الحزمة أيضًا على Cloudflare Pages بالمشروع `maximos-domadios-church`
   (الرابط <https://maximos-domadios-church.pages.dev/>) بالتوازي مع Firebase Hosting
   (`ADR-234`). إن لم تُضبط الأسرار بعد، تتخطى مهام Cloudflare النشر بإشعار دون إفشال المسار.
   - **روابط وسائط مستقلة عن النطاق (`ADR-236`):** تُحفظ روابط صور الموقع `/media/...` كمسارات نسبية داخل Firestore (وتُوحَّد تلقائيًا عند الحفظ من `/admin`)، ثم تُحوَّل وقت العرض إلى `Uri.base.origin` على الويب وإلى `AppConfig.siteOrigin` (`https://maximos-domadios-church.pages.dev`) على أندرويد/iOS. بعد نشر تحديث `firestore.rules`، يمكن للمالك تشغيل سكربت الترحيل `node tool/normalize_media_urls.mjs --dry-run` ثم `--apply` لتحويل الروابط القديمة (`maximos-domadios-church.web.app/media/` و`firebaseapp.com/media/` و`asafra-church-portal.web.app/media/`) إلى `/media/...`.
6. تأكد أن تشغيل **Deploy to Firebase and Cloudflare** على `main` أخضر في تبويب Actions.

ممنوع: الدفع مباشرة إلى `main`، و `git push --force`، وتعديل بيانات الإنتاج يدويًا من الكود.

النشر اليدوي (للطوارئ فقط، بحساب له صلاحية):
`flutter build web --release --wasm --no-web-resources-cdn --source-maps --dart-define=RECAPTCHA_SITE_KEY=<المفتاح> && ([ -z "$CF_WEB_ANALYTICS_TOKEN" ] || node tool/inject_cf_analytics.mjs build/web/index.html "$CF_WEB_ANALYTICS_TOKEN") && bash tool/build_sitemap.sh build/web/sitemap.xml && node tool/gen_og_shells.mjs --build-dir build/web --seed assets/seed/seed.json --verify && python3 tool/fingerprint_web_bundle.py build/web && python3 tool/fingerprint_icon_fonts.py build/web && node tool/gen_cf_headers.mjs build/web && npx firebase-tools deploy --only hosting:app,hosting:legacy-redirect --project asafra-church-portal`
(خطوة الخريطة تحتاج `GOOGLE_APPLICATION_CREDENTIALS`؛ بدونه تُبقي `web/sitemap.xml` الثابتة مع تحذير ولا توقف الأمر.)

### الأسرار والمتغيرات (GitHub ← Settings ← Secrets and variables ← Actions)

| الاسم | النوع | الاستخدام |
|---|---|---|
| `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` | سر | مفتاح JSON لحساب خدمة النشر (يُحفظ بلا أي أحرف زائدة)؛ تستخدمه مهام النشر والمعاينة والبذر، ومهمة البناء لقراءة المحتوى العام فقط لتوليد `sitemap.xml` |
| `FIREBASE_SERVICE_ACCOUNT` | سر | مفتاح JSON لحساب خدمة إرسال FCM. **مطلوب** لمسار `.github/workflows/push-sender.yml` (`workflow_dispatch`). هذا السر **مستقل** عن `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` ولا يُستبدل به. لا يُكتب في المستودع ولا في السجلات. أُضيف قبل إطلاق المرحلة 2 من 6H (28 نوفمبر 2026). |
| `FIREBASE_WEB_API_KEY` | متغير أو سر اختياري | غير مطلوب؛ يُستخرج تلقائيًا من `lib/firebase_options.dart` لإرسال رابط تعيين كلمة المرور للمشرف الجديد |
| `RECAPTCHA_SITE_KEY` | متغير | مفتاح reCAPTCHA Enterprise للويب (للنشر من `main` فقط) |
| `SENTRY_DSN` | متغير اختياري | غير مطلوب؛ الكود فيه DSN عام |
| `SENTRY_AUTH_TOKEN` | سر (مطلوب لتفعيل رفع الرموز) | رمز مصادقة Sentry (بصلاحيات `project:releases` و`org:read`) لرفع خرائط المصدر للويب (`deploy.yml`) ورموز Android (`android.yml` من `build/symbols`). عند عدم ضبطه يتخطى CI الرفع بإشعار `::notice::` دون فشل، وعند فشل الرفع أو انتهاء مهلته يُصدر تحذيرًا `::warning::` دون تعطيل النشر أو إصدار APK، مع الاستمرار في حذف ملفات `*.map` قبل النشر على Hosting (`ADR-164`) |
| `SENTRY_ORG` / `SENTRY_PROJECT` / `SENTRY_URL` | متغيرات اختيارية | لتجاوز القيم الافتراضية لـ `@sentry/cli`: المؤسسة `kerollos-0e`، المشروع `church-portal`، والخادم الإقليمي `https://de.sentry.io` |
| `CF_WEB_ANALYTICS_TOKEN` | متغير اختياري | رمز موقع Cloudflare Web Analytics؛ يُحقن فقط في بناء `main` للإنتاج (`ADR-130`) |
| `CLOUDFLARE_API_TOKEN` / `CLOUDFLARE_ACCOUNT_ID` | سرّان (المرحلة 2) | نشر واجهة الويب على Cloudflare Pages (`maximos-domadios-church`) ومعاينات PR. صلاحية الرمز: Cloudflare Pages Edit. عند غيابهما تتخطى `deploy.yml` مهام Cloudflare بإشعار `::notice::` دون فشل (`ADR-234`). لا تُخلط مع `wrangler.toml` الخاص بمرسل الإشعارات |

### أمان مفاتيح Firebase وتنبيهات GitHub Secret Scanning

مفتاح الويب في `lib/firebase_options.dart` هو **معرّف عام للمشروع** (Client Identifier) وليس سرًا وفق توثيق Google و Firebase الرسمي. يُدمج المفتاح في كود الواجهة ويُرسل علنًا في طلبات المتصفح، وحماية البيانات تعتمد على قواعد أمان Firestore (`firestore.rules`). أما App Check فهو مفروض على Firebase AI Logic فقط، وليس على Firestore، ولا يعمل على الويب إلا عند ضبط `RECAPTCHA_SITE_KEY`.
- تنبيه الأمان في GitHub (Secret Scanning Alert #1) جرى إغلاقه كـ **`false_positive`**.
- في workflow البذر (`.github/workflows/seed.yml`) لا يُكتب المفتاح كنص صريح، بل يُستخرج تلقائيًا أو يُقرأ من متغيرات البيئة.
- لحماية إضافية (Defense in depth): يُوصى في Google Cloud Console بحصر الـ APIs المسموح بها للمفتاح (API restrictions) على: Identity Toolkit و Firestore و App Check و Token Service. وإذا رغبت في تطبيق قيود نطاقات المتصفح (HTTP referrers) على مفتاح الويب، يجب توفير مفتاح منفصل للـ CI عبر GitHub Secret باسم `FIREBASE_WEB_API_KEY` حتى لا تُحظر طلبات `curl` في سير عمل البذر لعدم وجود متصفح (HTTP referrer).

### قياس الزيارات (Cloudflare Web Analytics — ADR-130)

يستخدم الموقع قياسًا خفيفًا للزيارات بدون ملفات تعريف ارتباط (cookies) عبر Cloudflare Web Analytics في `web/index.html` بعد اكتمال تحميل الصفحة (`window.load`):
- لا يجمع أي بيانات شخصية أو سلاسل استعلام (query strings)، ولا يضيف أي كود إلى حزمة Dart، ويعمل فقط على النطاق الإنتاجي الأساسي (`maximos-domadios-church.web.app`) مع تجاهل `.firebaseapp.com` و`localhost` وروابط المعاينة والمسار الابتدائي `/admin`.

### حماية بيئات المعاينة والتطوير داخل `/admin`

- خارج النطاقين الرسميين (`https://maximos-domadios-church.web.app` و`https://maximos-domadios-church.pages.dev`) أو نسخ أندرويد الإنتاجية (`SENTRY_ENVIRONMENT=production`)، يُعرض شريط تحذيري أحمر (`NonProdAdminBanner`) يوضّح أن البيئة غير إنتاجية وأن باقي الشاشات ما زالت تكتب مباشرةً على `asafra-church-portal`.
- تُحظر كتابة `settings/notifications` ومفاتيح الإشعارات الـ 7 داخل `settings/features` (`push`, `pushVapidKey`, `pushTypes`, `reminderLeads`, `reminderDefaultLead`, `reminderSources`, `notifyTypes`) في شاشة **«الإعلانات والإشعارات»** وبطاقة مفتاح VAPID في **«متقدم»**، بما يشمل نطاق `.firebaseapp.com` وروابط معاينة `pr-*.pages.dev` و`localhost`.
- **إعداد المالك المطلوب:**
  1. أضف المتغير `CF_WEB_ANALYTICS_TOKEN` في **GitHub ← Settings ← Secrets and variables ← Actions ← Variables** بقيمة رمز الموقع من Cloudflare لـ `maximos-domadios-church.web.app`، ثم ادمج أي تغيير إلى `main` لتشغيل بناء الإنتاج وحقن الرمز في الموقع الحي.
  2. لأن الاستضافة على Firebase وليست خلف وكيل Cloudflare، لا تتوفر قواعد حظر الجمع (Rules) الخاصة بالوكيل؛ لذلك يظل التنقل الداخلي (SPA) إلى `/admin` بعد الدخول من صفحة عامة محسوبًا في البيانات الخام، ويُستبعد عند العرض بإضافة فلتر `/admin*` في لوحة Cloudflare Web Analytics.

## 2. إضافة مشرف

الطريقة المفضلة (بدون أي بذر):

1. يُنشئ المسؤول التقني حسابًا للخادم في Firebase Console ← **Authentication** ← **Add user** (بريد إلكتروني + كلمة مرور مؤقتة).
2. يسجّل الخادم الدخول إلى `/admin` بهذا البريد وكلمة المرور؛ ولأن صلاحياته لم تُضَف بعد، يظهر له «معرّف الحساب» وزر **«نسخ كود حسابي»** في بطاقة التحقق (`AdminAccessDeniedCard`) — يضغط الخادم على **«نسخ كود حسابي»** ويرسل الكود إلى مالك اللوحة (كما يمكن نسخ الـ UID مباشرة من Firebase Console كبديل).
3. يدخل المالك إلى `/admin` ← **«المشرفون»** ← **«إضافة مشرف»**: يلصق الكود في خانة **«معرّف الحساب»** (ينظّف الحقل علامات الاتجاه الخفية والمسافات تلقائيًا)، ثم يُدخل البريد الإلكتروني ويختار الدور («محرر» أو «مالك (يدير المشرفين)»).
4. يغيّر المشرف الجديد كلمة المرور المؤقتة لاحقًا عبر «نسيت كلمة المرور؟».

- لا تستطيع تغيير دورك أو حذف نفسك (حتى يبقى مالك دائمًا). يُنصح بمالكَين على الأقل. كما ترفض نافذة **«إضافة مشرف»** إدخال معرّف حسابك الحالي أو معرّف مكرّر، ويُعطَّل زر إزالة تاريخ الانتهاء أثناء فتح أي نافذة حوار، وتتحقق اللوحة داخل معاملة Firestore (`PR-24.4`) من بقاء مالك نشط وغير منتهي الصلاحية واحد على الأقل عند تخفيض الدور أو الإيقاف أو التوقيت أو الإزالة. كذلك تفحص إجراءات **«مسح السجل»** في الإشعارات و**«متقدم»** (تقارير الأخطاء ومفتاح VAPID) ومفاتيح **«المساعد الذكي»** حداثة المستند (`updatedAt`) قبل الكتابة حتى لا تطمس تعديلات متزامنة، وتُظهر العمليات المجمّعة عدد العناصر المنفّذة عند فشل دفعة في المنتصف.
- **أول مالك فقط** (عندما لا يوجد مالك): في Firestore أنشئ `admins/<UID>` = `{"email": "...", "role": "owner"}` من
  الكونسول. (يوجد أيضًا مدخل `admin_email` في workflow البذر، لكنه يشغّل البذر كله — انظر التحذير بالأسفل؛ لا تستخدمه
  إلا بموافقة المالك ومع `only`.)
- **ملاحظة تشغيلية بعد نشر قواعد PR-23.3 (`sessionFresh()`):** يُشترط أن يكون آخر تسجيل دخول تفاعلي للمشرف خلال آخر 14 يومًا؛ أي جلسة أقدم من 14 يومًا ستُطلب منها إعادة تسجيل الدخول فور تنفيذ `firebase deploy --only firestore:rules`. كما أن مفتاح `push` العام وجميع حقول `install*` (13 حقلًا) مقصورة على المالك فقط، وقائمتا `phones` و`altars` في `settings/church` بسقف 10 عناصر لكل منهما وتُحفظان في كتابات منفصلة تلقائيًا من اللوحة.
- **حدود جلسة المشرف (PR-23.5):** على الأجهزة المشتركة (بدون «افتكرني»): حد خمول 30 دقيقة وحد أقصى مطلق 8 ساعات؛ على الجهاز الشخصي («افتكرني»): حد أقصى مطلق 14 يومًا. عند انتهاء الجلسة (حتى بعد السكون مع تعديلات غير محفوظة) تُغلَق اللوحة فورًا دون نافذة «متابعة التعديل»، وعند تعذّر `signOut()` تُقفَل الشاشة مع زر «إعادة محاولة الخروج».

## 3. البذر (Seed) بأمان

`assets/seed/seed.json` هو المحتوى الأولي، يُولَّد من `tool/gen_seed.py` (لا يُعدَّل يدويًا؛ CI يفشل إن لم يتطابق).
يُرفع إلى Firestore بـ `tool/seed_firestore.js` أو workflow **Seed Firestore** (يدوي، بيئة `production`).

| الخيار | ماذا يفعل | الخطر |
|---|---|---|
| (بدون خيارات) | ينشئ كل مستند **غير موجود** ويترك الموجود | **يعيد إنشاء ما حذفه المشرفون** |
| `only=a,b` | مجموعات محددة فقط | أقل خطرًا — استخدمه دائمًا |
| `fill_missing` | **بالإضافة** للإنشاء العادي، يضيف الحقول الناقصة للمستندات الموجودة دون تغيير أي قيمة | لا يقلل الخطر: ما زال **يعيد إنشاء المستندات المحذوفة**؛ استخدمه دائمًا مع `only` |
| `--dry-run` (محليًا) | يطبع ما سيفعل دون كتابة | آمن |
| **`force`** | **يستبدل المستندات الموجودة** ويحذف المعرفات المتقاعدة | **ممنوع على الإنتاج** — يمسح تعديلات اللوحة |

القواعد:
- **لا تشغّل البذر على الإنتاج بدون موافقة صريحة من المالك**، ولا تستخدم `force` أبدًا.
- لا تشغّله بدون `only`.
- الخياران الوحيدان اللذان يقللان الخطر هما `only` (مجموعات أقل) و `--dry-run` (بدون كتابة).
- جرّب أولًا: `cd tool && npm install && node seed_firestore.js --dry-run --only <مجموعة>`.
- لحذف عنصر مبذور بشكل دائم: احذفه من `tool/gen_seed.py` **وأضف معرفه** تحت اسم مجموعته في قاموس `retired` داخل
  نفس الملف (المولّد يرفض حذف معرف دون تقاعده، ويكتب `tool/retired_seed_ids.json`)، ثم `python3 tool/gen_seed.py`.

### إكمال حقول الظهور (`tool/backfill_visibility.js` — #143 / ADR-094)

القراءات العامة ستنتقل إلى استعلامات مفلترة (`visible == true` و `deletedAt == null`، و `active` في `seasons`).
فلتر المساواة في Firestore **لا يطابق أبدًا مستندًا ينقصه الحقل**، لذلك تحتاج المستندات القديمة إضافة هذه الحقول مرة واحدة.
السكربت يكتب **الحقول الناقصة فقط** (`deletedAt: null`، `visible: true`، و `active: true` للمواسم) ولا يغيّر أي قيمة موجودة
ولا `updatedAt` / `updatedBy`، وتشغيله أكثر من مرة آمن.

**لا يُشغَّل على الإنتاج إلا بموافقة صريحة من المالك**، وبهذا الترتيب:
```bash
cd tool && npm install
node backfill_visibility.js --dry-run   # يطبع العدد لكل مجموعة دون كتابة
node backfill_visibility.js --apply     # يكتب الحقول الناقصة
node backfill_visibility.js --dry-run   # يجب أن يطبع "0 docs need backfill"
```
بعد `0 docs need backfill` وتطبيق تحويل الاستعلامات العامة (`#209`) ونشر `1.0.7+8` (`PR 7.1` / `a0b9515` + Checklist A)، يشدّد `PR 7.2` (`ADR-102`) قواعد القراءة في `firestore.rules` على جميع مجموعات المحتوى و`pages` (`visible == true && deletedAt == null`، و`active == true && deletedAt == null` في `seasons`)؛ وبعد النشر تُراجع طلبات REST غير المصادق عليها للتحقق من رجوع `403` للمستندات المخفية أو المحذوفة و`200` للاستعلامات المفلترة (Checklist B).

## 4. متابعة Sentry

1. ادخل <https://sentry.io> ← المؤسسة `kerollos-0e` ← المشروع `church-portal` ← **Issues**.
2. فلتر **Environment = `production`** (الموقع المباشر). `preview` = معاينات PR، `ci` = بناء CI.
3. لكل مشكلة: الوسم `route` (الصفحة)، و `section` (مثل `content:meetings` لفشل تحميل مجموعة، `assistant`، `contact`، `admin`).
4. اختبار الوصول: في `/admin` ← «الأقسام والصفحة الرئيسية» ← «تقارير الأخطاء» ← **«إرسال خطأ تجريبي»** (للمالك)،
   ثم ابحث عن مشكلة `Test error from /admin (ignore)` بوسم `test: true`.
5. **Uptime**: مراقب uptime في Sentry يرسل تنبيهًا إن توقف الموقع. التنبيهات تصل لبريد المطوّر. Seer / Autofix مفعّل.
6. لإيقاف كل التقارير فورًا: مفتاح «إرسال تقارير الأخطاء (Sentry)». على الويب تُؤجَّل تهيئة Sentry حتى اكتمال عرض المحتوى الأول (`ContentReady.whenIdle`، `ADR-195`) وتُرسَل الأحداث المنقّاة مباشرةً عبر `HttpTransport` في Dart دون تحميل حزمة `bundle.tracing.min.js`.
7. **تفعيل رفع خرائط المصدر ورموز Android (`ADR-150` / `ADR-163`):**
   - أنشئ Organization Auth Token (أو رمز بصلاحيات `project:releases` و`org:read`) من إعدادات Sentry للمؤسسة `kerollos-0e` (منطقة EU: `https://de.sentry.io`).
   - أضفه كسر في **GitHub ← Settings ← Secrets and variables ← Actions ← Secrets** باسم `SENTRY_AUTH_TOKEN` (اختياريًا يمكنك ضبط المتغيرات `SENTRY_ORG` / `SENTRY_PROJECT` / `SENTRY_URL` إذا تغيّرت القيم الافتراضية).
   - يحقن `deploy.yml` معرّفات التصحيح (`sentry-cli sourcemaps inject`) قبل تبصيم الحزمة (`tool/fingerprint_web_bundle.py`) لضمان مطابقة بصمة `main.<hash>.dart.js` للمحتوى النهائي، ثم يرفع خرائط المصدر المبصّمة قبل حذف ملفات `*.map`.
   - بعد النشر التالي على `main` (`deploy.yml`) أو وسم `apk-v*` (`android.yml`):
     1. تحقق في سجل GitHub Actions من ظهور `Uploading web source maps to Sentry` أو `Uploading Android debug symbols to Sentry` بنجاح.
     2. تحقق أن طلب `https://maximos-domadios-church.web.app/main.<hash>.dart.js.map` يرجع **HTTP 404** (ملفات `.map` تُحذف قبل النشر ومستبعدة في `firebase.json`).
     3. أرسل خطأً تجريبيًا من `/admin` وتأكد في Sentry من ظهور أسماء ملفات وأسطر Dart الحقيقية دون أخطاء `js_invalid_sourcemap_location` أو `js_missing_sources_content`، وتأكد في أحداث Android من فك رموز `libapp.so`.
8. الخطة التعليمية تنتهي **3 نوفمبر 2027**.

## 5. مشاكل شائعة وحلولها

| المشكلة | السبب المحتمل | الحل |
|---|---|---|
| تظهر في التذييل «تعرض البيانات المحفوظة مع التطبيق» على الموقع المباشر | **أُصلح في PR #30 (ADR-038)**: كان تيار لا تثبت قيمته نفسها (مستند اختياري غير موجود أو مجموعة فارغة) يبقى على النسخة المدمجة إذا لم يُجب فحص `settings/church` في وقته. إن ظهرت الآن فالتطبيق فعلًا على النسخة المدمجة: لا اتصال، أو خطأ صلاحيات في قراءة مجموعة | تحقق من الاتصال ومن سجل Sentry (`content:<اسم>`)، ومن قواعد Firestore. لا تُخفِ الرسالة |
| خريطة الموقع لا تحتوي صفحة جديدة | الخريطة تُولَّد عند النشر فقط (PR #30) | أعد تشغيل **Deploy to Firebase** على `main` (Re-run) أو انتظر النشر التالي. إن ظهر تحذير `sitemap:` في سجل مهمة build فقد نُشرت الخريطة الثابتة الاحتياطية |
| حفظ في اللوحة يفشل بـ `permission-denied` | حقل غير مسموح في `firestore.rules`، أو طول أكبر من الحد، أو الحساب ليس مشرفًا | راجع حدود الحقل؛ المطور يضيف الحقل للقواعد والنموذج والمخطط والبذور معًا |
| المساعد غير ظاهر | أحد المفتاحين («قسم اسأل الكنيسة ظاهر» / «تفعيل المساعد الذكي») مُطفأ، أو App Check لم يعمل، أو أنت على قناة معاينة (بلا مفتاح reCAPTCHA) | فعّل المفتاحين؛ تحقق من `RECAPTCHA_SITE_KEY` وتسجيل App Check |
| المساعد يقول تعذّر الحصول على إجابة | على الويب: حصة Gemini أو App Check أو نموذج مرفوض. على Android: الـ Worker رفض السؤال قبل Gemini (تعليمات أطول من الحد، أو السر غير موجود). الحالة تظهر في Sentry كـ `assistant worker 400 bad_request` | الويب: راجع Sentry وأفرغ حقل «النموذج». Android: من `main` بعد السحب نفّذ `npx wrangler deploy` (لا حاجة لإعادة بناء الـ APK إذا تغيّر الـ Worker فقط) |
| على Android تعرض صفحة `/ask` رسالة «المساعد غير مُفعَّل في هذا الإصدار» مع خطأ `admin-restricted-operation` أو `operation-not-allowed` | مزوّد تسجيل الدخول المجهول (**Anonymous**) مُعطَّل في Firebase Console، فلا يستطيع `WorkerAssistantModel` إصدار رمز مصادقة للزائر غير المشرف (Sentry `CHURCH-PORTAL-18` / `CHURCH-PORTAL-19`). يُغلق التطبيق المحاولات المتكررة تلقائيًا خلال الجلسة ويخفي زر «إعادة المحاولة» ويعرض أزرار التواصل والاتصال وواتساب | نفّذ خطوات دليل المالك بالأسفل لتفعيل **Anonymous** في Firebase Console (دون تعديل قواعد Firestore أو إعادة نشر الـ Worker أو بناء APK جديد) |
| زائر وصل لحد 3 أسئلة | الحد اليومي على الجهاز | يتجدد عند منتصف ليل القاهرة؛ يمكن رفعه في «أقصى عدد أسئلة لكل جهاز في اليوم» |
| صفحة قسم أو صفحة مخصصة تقول «غير متاحة» | `visible` مُطفأ، أو الرابط (slug) خطأ، أو قسم `customSections` / `customPages` موقوف | راجع العنصر والمفتاح |
| نوع رسالة جديد لا يظهر في النموذج | «ظاهر في النموذج» مُطفأ أو لم يُضغط «حفظ» | فعّله واحفظ (منذ PR #23 القائمة المحفوظة تحل محل الافتراضية دائمًا) |
| أيقونات تظهر فارغة بعد نشر | خط أيقونات قديم مخزّن | التبصيم في CI يحلها؛ تأكد أن خطوة `fingerprint_icon_fonts.py` تعمل |
| رسالة «عدّل مشرف آخر هذه البيانات» | تعديل متزامن | اضغط «إعادة التحميل» (تفقد التعديلات غير المحفوظة) أو انسخها أولًا |
| الثيم لم يتغير في المناسبة | «تبديل الثيم تلقائيًا» مُطفأ أو الفترة غير مضافة | فعّل التبديل وأضف الفترة في الجدول |
| الفيديو لا يعمل في الواجهة | «حركة الواجهة والفيديو» مُطفأ، أو الزائر فعّل تقليل الحركة/توفير البيانات | تظهر الصورة الثابتة أو اللوحة تلقائيًا؛ هذا سلوك مقصود. (لا توجد مكتبة فيديو يوتيوب بعد PR #25.) |
| الصورة «كبيرة جدًا حتى بعد الضغط» | أكبر من 700 ك.ب بعد الضغط | قصّ الصورة أو استخدم «رابط صورة» |
| بناء CI يفشل في «Seed JSON matches its generator» | عُدّل `gen_seed.py` دون إعادة التوليد | `python3 tool/gen_seed.py` ثم commit لـ `seed.json` وملفات المعرفات |
| بناء CI يفشل في «Check web bundle size & deferred chunk isolation» | حزمة `main(<hash>)?.dart.js` تجاوزت سقف الحجم (1,162,000 بايت بتنسيق gzip)، أو تسرب رمز من الوحدات المؤجلة الـ 26 أو المصادر المحظورة الـ 24 (مثل `latest_10y.dart` أو `firebase_auth` أو `firebase_app_check` أو `generated_*_localizations.dart` أو `firebase_ai`)، أو نقص ملفات خطوط OpenType أو عائلة `Roboto` أو وجود تكرار `duplicateAssets` لنفس ملف الخط بين أكثر من عائلة في `FontManifest.json` (`ADR-126` / `ADR-128` / `ADR-237`) | تأكد من استيراد الوحدات المؤجلة بصيغة `deferred as` (عبر `router_pages_web.dart` على الويب)، وتسجيل `IBMPlexSansArabic` مرة واحدة تحت عائلة `Roboto` (مع بقاء `Lalezar` و`Ruqaa`) في `pubspec.yaml`/`FontManifest.json` دون تكرار ملفات الخطوط عبر العائلات، وفحص مخرجات `flutter build web --release --wasm --no-web-resources-cdn --source-maps && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web` محليًا (على نسخة Flutter المثبتة `3.50.0`). إن تغيرت بيانات `Africa/Cairo` شغّل `dart run tool/gen_cairo_tz.dart` |
| فتح «إعدادات المواسم» بعد «اليوم والبث المباشر» يُظهر خطأ أحمر أو شاشة فارغة | **أُصلح في PR #36** (Sentry CHURCH-PORTAL-9): الشاشتان تحفظان في نفس المستند `settings/features` بحقول مختلفة، وكانت اللوحة تعيد استخدام نموذج الشاشة الأولى | لا شيء مطلوب بعد النشر. إن ظهر مجددًا حدّث الصفحة وأبلغ المطور مع رابط Sentry |
| أخطاء Firestore `exclusive access` أو `INTERNAL ASSERTION FAILED (ID: b815)` عند فتح أكثر من تبويب على الويب | **أُصلح في ADR-078** (Sentry `CHURCH-PORTAL-A/B/C/D/E/G/K`): كانت تهيئة الويب تستخدم القفل الحصري لتبويب واحد في IndexedDB؛ التبويبات المتعددة تستخدم الآن `WebPersistentMultipleTabManager` على الويب فقط (دون كتم في Sentry) | إن ظهر الحدث بعد النشر لوجود تبويب قديم ما زال ممسكًا بالقفل، **أغلق أو أعد تحميل كل التبويبات المفتوحة قبل النشر أولًا، ثم أعد تحميل التبويب المتأثر**؛ وإن تكرر بعد ذلك على الإصدار الجديد افتح التذكرة في Sentry للمتابعة |
| أثناء البث لا تظهر شارة «مباشر» الصغيرة في الرئيسية | مقصود (PR #35، ADR-044): الرئيسية تعرض الشريط الأحمر وحده وفيه زر «شاهد البث»؛ الشارة تظهر في باقي الصفحات | لإظهار الاثنين في الرئيسية أوقف «إخفاء شارة البث في الرئيسية عند ظهور الشريط» في «اليوم والبث المباشر» |
| اختبارات Flutter تفشل محليًا بأخطاء websocket | proxy | `export NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost` |
| إشعارات Android لا تصل أو تتأخر في مواعيدها | مدراء البطارية والقتل الصارم للتطبيقات في الخلفية في واجهات Xiaomi/Oppo/Samsung/Huawei | وجّه المستخدم لفتح شاشة «فحص الإشعارات والبطارية» عبر المسار المباشر داخل التطبيق (`/notifications/battery`) لتفعيل البدء التلقائي واستثناء توفير البطارية |

### تشغيل المساعد على Android: تفعيل تسجيل الدخول المجهول (Anonymous) في Firebase Console (دليل المالك)

في تطبيق Android المثبّت خارج المتجر (APK)، تُرسل صفحة `/ask` الأسئلة إلى Cloudflare Worker (`POST /assistant`) باستخدام رمز مصادقة Firebase Auth ID token. المشرف المسجّل دخوله يستخدم جلسته الحالية، أما الزائر العادي فيعتمد على `FirebaseAuth.instance.signInAnonymously()`. عند تعطيل مزوّد **Anonymous** في Firebase Console، يلتقط التطبيق خطأ `[firebase_auth/admin-restricted-operation]` أو `[firebase_auth/operation-not-allowed]` أثناء تهيئة الصفحة (`warmUp`) أو عند أول سؤال، ويُفعّل قاطع دائرة للجلسة (صفر محاولات إعادة تلقائية وتقرير واحد منقّى فقط إلى Sentry خلال الجلسة)، ويخفي زر **«إعادة المحاولة»** مع عرض أزرار **«تواصل معنا»** و**«اتصال»** و**«واتساب»**.

**خطوات التفعيل اليدوية في Firebase Console (للمالك فقط):**
1. افتح **Firebase Console** واختر المشروع **`asafra-church-portal`**.
2. انتقل إلى **Build** ← **Authentication** ← **Sign-in method**.
3. اختر **Anonymous** (أو اضغط **Add new provider** ← **Anonymous** إذا لم يكن ظاهرًا في القائمة).
4. فعّل مفتاح **Enable** ثم اضغط **Save**.
5. تأكد أن **Anonymous** يظهر بحالة **Enabled** إلى جانب **Email/Password** (لا تُعطّل **Email/Password** لأنه مستخدم لتسجيل دخول المشرفين في `/admin`).
   - *ملاحظة أمان:* لا تحتاج هذه الخطوة إلى تعديل `firestore.rules` أو نشر Cloudflare Worker أو إعادة بناء الـ APK؛ فصلاحيات المشرفين في `firestore.rules` مقصورة على وجود مستند `admins/{uid}`، ولا يمنح الحساب المجهول أي صلاحيات إدارية.

**التحقق من استعادة الخدمة على تطبيق Android:**
1. افتح تطبيق Android (APK) على جهاز غير مسجّل الدخول في `/admin` (أو بعد مسح بيانات التطبيق).
2. افتح صفحة **`/ask`** وتأكد من عدم ظهور رسالة «المساعد غير مُفعَّل في هذا الإصدار».
3. أرسل سؤالًا حقيقيًا (مثل: مواعيد قداس الجمعة) وتأكد من وصول إجابة فعلية من الـ Worker.
4. راجع Sentry (`kerollos-0e` / `church-portal`، بيئة `production`) وتأكد من توقف أحداث `[firebase_auth/admin-restricted-operation]` و`[firebase_auth/operation-not-allowed]`.
5. تأكد أن **`/admin`** ما زال يتطلب حساب مشرف بالبريد وكلمة المرور مسجّلًا في `admins/{uid}`.

## 6. تشغيل ونشر تطبيق Android وتحديثاته (ADR-058)

تطبيق Android يُبنى كحزمة أندرويد مستقلة (APK) منفصلة حسب المعمارية لتوفير الحجم واستهلاك البيانات، ويعمل بالتوازي مع البوابة الإلكترونية دون أي تكلفة إضافية على خطة Spark المجانية (+0 قراءات/كتابات Firestore للزوار).

### مسار البناء والنشر التلقائي (`.github/workflows/android.yml`)
- **المُشغّل (Trigger):** يُشغّل المسار تلقائياً عند دفع وسم إصدار جديد بالصيغة `apk-v*` (مثل `apk-v1.0.1`)، أو يدوياً عبر `workflow_dispatch` للمعاينة والفحص.
- **الإصدار في المستودع:** `pubspec.yaml` هو `1.0.4+5` (الاسم `1.0.4`، رقم البناء `5`). آخر وسم منشور هو `apk-v1.0.3` (البناء `4`). وسم `apk-v1.0.4` لا يُدفع مع طلب الإصدار؛ يُدفع على commit الدمج بعد دمجه. Gradle يقرأ رقم البناء من `pubspec.yaml`، وتقسيم المعمارية يجعل versionCode للحزمة `2005` لـ arm64 و`1005` لـ arm32.
- **الحزم المنفصلة (Split APKs):** يُنتج المسار حزمتين منفصلتين:
  - `church-portal-arm64.apk` (`app-arm64-v8a-release.apk`): للأجهزة الحديثة (64-bit).
  - `church-portal-arm32.apk` (`app-armeabi-v7a-release.apk`): للأجهزة القديمة (32-bit).
- **ميزانية الحجم الصارمة:** يفشل البناء في CI فوراً قبل الرفع أو النشر إذا تجاوز حجم حزمة `arm64` حد 20 ميجابايت (20,971,520 بايت)، أو حزمة `arm32` حد 18 ميجابايت (18,874,368 بايت).
- **الضغط والتوافق:** يُستخدم مصغّر ومحسّن الأكواد R8 (`isMinifyEnabled = true`, `isShrinkResources = true`) مع إزالة الموارد الفائضة، وتفعيل `coreLibraryDesugaring` عبر حزمة `com.android.tools:desugar_jdk_libs:2.1.5` مع Java 17 لدعم دوال التواريخ والوقت الحديثة على إصدارات أندرويد القديمة (minSdk 21).

### التوقيع الرقمي ومفاتيح الإنتاج (Keystore & Signing)
- تُحفظ مفاتيح التوقيع للإنتاج في أسرار GitHub (GitHub Secrets):
  - `ANDROID_KEYSTORE_BASE64`: ملف `release.jks` مشفر بـ base64.
  - `KEYSTORE_PASSWORD` / `ANDROID_KEYSTORE_PASSWORD`: كلمة مرور مستودع المفاتيح.
  - `KEY_ALIAS` / `ANDROID_KEY_ALIAS`: الاسم التعريفي للمفتاح.
  - `KEY_PASSWORD` / `ANDROID_KEY_PASSWORD`: كلمة مرور المفتاح الخاص.
- **لا تراجع إلى debug في الإصدار:** وسم `apk-v*` يضبط `ANDROID_REQUIRE_RELEASE_SIGNING=true`. إن غاب ملف المفتاح أو كلمة المرور أو الاسم التعريفي يفشل Gradle ولا يوقّع بمفتاح debug. بعد البناء يرفض المسار شهادة `Android Debug` وأي شهادة ليست SHA-256 `8e51051168246d44a66d11462d326824302a9015761613d993ee7dd2d0b97554` (مفتاح `apk-v1.0.1` و`apk-v1.0.2`). مسارات الـ PR والبناء المحلي بلا مفتاح ما زالت تستخدم debug، وهذه الحزم لا تُنشر.
- **تحديث فوق النسخة المثبتة:** `apk-v1.0.0` موقّع بشهادة Android Debug مختلفة، لذلك لا يُثبَّت فوقه إصدار أحدث. من ثبّته يحذف التطبيق مرة واحدة ثم يثبّت حزمة موقّعة بمفتاح الإصدار. من ثبّت `1.0.1` يستطيع التحديث إلى `1.0.2` وما بعده بدون حذف، ما دام السر نفسه في GitHub. لا تُنشئ مفتاحًا جديدًا.

### ملف بيان التحديثات (`version.json`)
- تُشغّل أداة `tool/make_apk_manifest.mjs` بعد بناء الحزم لحساب بصمات SHA-256 وأحجام الملفات بدقة واستخراج أرقام البناء ورسائل الإصدار باللغتين العربية والإنجليزية.
- لتعديل `minSupportedBuild` في ملف `version.json` منشور دون إعادة بناء حزم APK أو تغيير التوقيع أو البصمات، تُستخدم أداة `tool/patch_manifest_min_build.mjs <in.json> <minSupportedBuild> [out.json]` (تتحقق من `1 <= minSupportedBuild <= build` وسلامة `certSha256` و`apks` وتترك `version` و`build` و`certSha256` و`apks` دون تغيير) قبل إعادة النشر عبر `tool/publish_hosting_file.js`.
- يُنشر ملف البيان إلى Firebase Hosting على المسار `/app/android/version.json` (وتنقله كل عملية نشر للكود `deploy.yml` من الموقع الحي حتى لا يختفي) وتُضبط ترويسات التخزين المؤقت له في `firebase.json` بـ `no-cache, no-store, must-revalidate` لضمان معرفة الهواتف بوجود أي تحديث فوري دون كاش قديم.

### خط مزامنة قراءات القطمارس والسنكسار وتنظيف المحذوفات اليومي (Cloudflare Worker — ADR-063، ADR-095، ADR-166)
- تم نقل مسار الجلب والمزامنة اليومية من مسار GitHub Actions القديم (`synaxarium.yml`) إلى محرك Cloudflare Worker عبر المؤقت الزمني الرابع:
  - `0 15,16 * * *` (Cron 4): يعمل يومياً عند 15:00 UTC و16:00 UTC لتغطية لحظة انتقال اليوم الطقسي القبطي في الساعة 18:00 بتوقيت القاهرة طوال العام في التوقيت الصيفي (EEST = UTC+3) والتوقيت الشتوي (EET = UTC+2) دون تكرار الكتابة بفضل فحص KV (`PUSH_KV`).
  - يستدعي المحرك أولًا دالة `syncDailyReadingsAndSynaxarium` (`tool/readings_syncer.js`) لجلب قراءات القطمارس العربية (`languageId=3`) وعناوين الأعياد والسنكسار الإنجليزية (`languageId=2`) من Katameros API (`api.katameros.app`) بمهلة `AbortController` وإعادة محاولة واحدة، وتُبلّغ أخطاء الجلب أو كتابة Firestore إلى Sentry (`section: readings_syncer`) دون تعطيل `purgeExpiredTrash` (`tool/push_daily.js`) لحذف المستندات المنتهية التي مضى على حذفها ٣٠ يومًا فأكثر (`deletedAt <= cutoff` في «المحذوفات مؤخرًا») نهائيًا عبر `:batchWrite` للمجموعات الـ 12 ومجموعة `contact_messages` مع تنظيف وسائطها المضمّنة (`media/{id}` وسجل `admin_revisions` بحد `pageSize: 300`) ضمن دفتر موحّد لـ **45 طلبًا فرعيًا** طوال Cron 4؛ ويُتخطّى تحديث سياق مساعد Android (`asst:grounding` في `PUSH_KV`) داخل Cron 4 إذا نفّذ التنظيف عمليات كتابة أو لم يبقَ رصيد كافٍ (`< 13` طلبًا فرعيًا)، إذ يحدّث Cron 3 السياق تلقائيًا أربع مرات يوميًا (`PR-24.7b`).
  - يعتمد الحفظ المزدوج: كتابة الوثيقة ثنائية اللغة في مسار Firestore REST `readings/<YYYY-MM-DD>` عبر حساب الخدمة (بقراءة مفردة `get` فقط للجمهور في `firestore.rules` مع منع `list` ومنع أي كتابة من العملاء)، وتخزين نسخة مؤقتة في Cloudflare KV تحت المفتاح `reading:<YYYY-MM-DD>` لمدة 7 أيام بعد نجاح كتابة Firestore فقط.
  - يقرأ التطبيق ملفات الاستضافة `/data/today.json` و`/data/readings/<date>.json` أولًا مجانًا، وعند انتهاء صلاحيتها أو رجوع `404`/`410` يرجع تلقائيًا إلى `readings/<date>` في Firestore ويخزّن النتيجة محليًا في `SharedPreferences` (بقراءة Firestore واحدة كحد أقصى لكل يوم قديم غير مخبأ).
- ألغى هذا النقل الحاجة لمسار GitHub Actions القديم ومسار منع السبات (`keepalive.yml`) وضمن استقرار المهام السحابية وفق بنية Zero-Budget.

### آلية التحديث من داخل التطبيق (In-App Updates)
- يفحص التطبيق ملف البيان `/app/android/version.json` من الاستضافة مباشرةً على أندرويد دون اشتراط تعديل `installApkBuild` في لوحة التحكم (بمهلة اتصال واستجابة لا تتجاوز **8 ثوانٍ** عبر `PlatformAppUpdater.manifestTimeout` لمنع التعليق عند ضعف الشبكة، مع تراجع صامت عند انقطاع الاتصال — ADR-192).
- عند توفر إصدار أحدث اختياري (`build > currentBuild` و`currentBuild >= minSupportedBuild`) يظهر شريط تنبيه قابل للإغلاق للمستخدم.
- يدعم التحميل استئناف التنزيل عبر ترويسة `Range` في HTTP عند انقطاع الشبكة.
- يتحقق التطبيق إلزامياً من مطابقة بصمة SHA-256 للحزمة المحملة مع البيان، ويتأكد من توقيع الحزمة بنفس شهادة التطبيق المثبت عبر `PackageManager`.
- يطلب التطبيق إذن تثبيت الحزم غير المعروفة (`REQUEST_INSTALL_PACKAGES`) إن لم يكن ممنوحاً، ثم يفتح موجه التثبيت عبر `FileProvider` (`${applicationId}.updates`).
- إن كان رقم البناء الحالي أقل من `minSupportedBuild`، يفتح التطبيق نافذة التحديث الإلزامي (`UpdateSheet`) تلقائيًا عند التشغيل بشكل غير قابل للإغلاق (حتى عند تفعيل وضع القراءة المركّزة `focusMode`) حتى يُحدّث المستخدم التطبيق. تُضبط القيمة عند الإصدار بالمتغير `APK_MIN_SUPPORTED_BUILD` في إعدادات GitHub (الافتراضي 1) وتتفعّل فور نشر `/app/android/version.json` دون أي تعديل يدوي في Firestore.

### أداء التطبيق، شاشة البداية والتنقل الموحد (ADR-062, ADR-064)
- **شاشة بدء التشغيل الرسمية (Launch Splash):** تم ضبط لون خلفية بدء تشغيل التطبيق على لون الكريم `#FBF3E4` مع ختم الكنيسة لجميع إصدارات أندرويد (بما فيها Android 12+ عبر `windowSplashScreenBackground` في `values-v31` والوضع الليلي)، لمنع الوميض الأبيض أو الأسود عند الفتح البارد (`INV-SPLASH-01`).
- **سلاسة الرسوميات وتوفير الطاقة والبطارية (`INV-PERF-01`، ADR-068):** على الهاتف لا فيديو خلفية ولا سحب ولا أشعة ضوء؛ صورة poster ثابتة. سطح المكتب في المتصفح يبقي الحركة. كما تتوقف ميقاتيات نقطة البث الحي (`_PulseDot`) ومربعات التحميل (`SkeletonBox`) على الهواتف، وتُتجاوز طبقات التلاشي (`Reveal`) أثناء التمرير.
- **مساحة شريط التطبيق العلوي للهواتف (`INV-APPBAR-01`):** حذف زر تبديل اللغة من شريط التطبيق العلوي على الشاشات التي يقل عرضها عن 600 بكسل لتوفير مساحة أفقية تتجاوز 54 نقطة، مما يمنح عنوان الكنيسة المختصر مساحة قراءة رحبة ويمنع تداخله نهائياً مع لسان ختم الكنيسة، مع بقاء زر تبديل اللغة متاحاً بسهولة داخل القائمة الجانبية (Drawer).
- **التنقل وسهم الرجوع الفردي (`INV-NAV-01`, `INV-NAV-02`):** صفحة تفاصيل البطارية (`/notifications/battery`) تعتمد تخطيط الصفحة القياسي بدون شريط مكرر، ويعود زر الرجوع بها وسهم النظام إلى شاشة الإشعارات (`/notifications`). في صفحات التفاصيل (`ItemDetailPage`)، يظهر سهم الرجوع فقط في شريط التطبيق العلوي للهواتف لمنع تكرار الأسهم.
- **انسيابية شاشة تفضيلات الإشعارات (`/notifications`):** إزالة بطاقة تحسين بطارية المصنعين الدائمة من واجهة الإشعارات لتتدفق التفضيلات مباشرة من بطاقة الحالة إلى قنوات الإشعارات والتذكيرات دون تشويش بصري، مع طلب أذونات النظام التفاعلية فور النقر على أي مفتاح إشعار إن لم تكن ممنوحة مسبقاً.

### تشغيل إشعارات الويب وتوجيه المتصفحات (Web Push & Browser Guidance — ADR-065)
1. **تجربة طلب الإذن التفاعلية (User Gesture & Onboarding):**
   - التزاماً بسياسات أمان المتصفحات (Chrome, Safari, Firefox, Edge)، لا يتم طلب إذن الإشعارات تلقائياً عند فتح شاشة `/notifications` نهائياً (Zero page-load permission call) حتى لا يُصنف الموقع كمزعج أو يُحظر من قِبل المتصفح.
   - إذا كان الإذن في حالته الافتراضية (`default`)، تعرض الصفحة بطاقة بارزة تدعو المستخدم للسماح: «السماح بإشعارات المتصفح»، مع توضيح الفائدة.
   - النقر على أي مفتاح إشعار يطلب إذن المتصفح تفاعلياً؛ وفور الموافقة يتم استخراج رمز FCM للويب وتسجيل المواضيع المحددة فوراً في طابور `push_queue` بـ Firestore عبر `WebPushRepository` مع فرض حد المعدل لكل رمز (`push_rate_tokens` — المرحلة 2 في ADR-138؛ أي متصفح ويب يحتفظ بنسخة مخبأة قديمة قبل المرحلة 1 يحتاج إلى إعادة تحميل الصفحة لمزامنة اشتراكات الإشعارات).
2. **متصفحات التطبيقات الداخلية (In-App Browsers):**
   - المتصفحات المدمجة داخل تطبيقات التواصل (مثل Telegram و WhatsApp و Facebook و Instagram و TikTok والمتصفحات المدمجة عبر Android WebView `; wv`) تحظر واجهات برمجة إشعارات الويب (Push API & Service Workers).
   - تكتشف الصفحة هذه البيئات تلقائياً وتعرض بطاقة إرشادية توضح للمستخدم ضرورة فتح الموقع في المتصفح الأساسي، مع زر مخصص «نسخ الرابط للمتصفح» ينسخ الرابط بضغطة واحدة مع رسالة تأكيد.
3. **أجهزة iPhone ومتصفح Safari (iOS 16.4 وما بعده):**
   - تفرض Apple عدم إمكانية استقبال إشعارات الويب إلا بعد إضافة الموقع إلى الشاشة الرئيسية كتطبيق ويب تقدمي (PWA).
   - عند فتح الصفحة في تبويب Safari العادي، تعرض واجهة الإشعارات دليلاً بصرياً من 3 خطوات («إضافة إلى الصفحة الرئيسية» Add to Home Screen).
   - بمجرد تشغيل التطبيق من أيقونة الشاشة الرئيسية (`isStandalone: true`)، تختفي بطاقة التثبيت وتظهر فوراً بطاقة طلب الإذن ومفاتيح القنوات.
4. **حل مشكلة حظر الإذن (Permission Denied):**
   - إذا اختار المستخدم حظر الإشعارات مسبقاً (`denied`)، تعرض الصفحة دليلاً لاستعادة الإذن من إعدادات المتصفح:
     - **متصفح Google Chrome (كمبيوتر وأندرويد):** النقر على أيقونة القفل أو شريط الضبط بجوار رابط الموقع في شريط العناوين -> «أذونات الموقع» (Site settings) -> تغيير «الإشعارات» (Notifications) إلى «سماح» (Allow).
     - **متصفح Safari على أجهزة Mac (macOS Safari):** فتح Safari ← الإعدادات (Settings) ← مواقع الويب (Websites) ← الإشعارات (Notifications) ← تحديد موقع الكنيسة وتغييره إلى «سماح» (Allow).
     - **تطبيق الويب المثبت على iPhone (iOS PWA):** الذهاب إلى إعدادات الهاتف (iPhone Settings) ← الإشعارات (Notifications) ← كنيسة مكسيموس ودوماديوس (Church App) ← تفعيل «السماح بالإشعارات» (Allow Notifications).
   - بعد تعديل الإذن، ينقر المستخدم على زر «إعادة فحص الإذن» لفحص الحالة وتحديث الواجهة والمفاتيح فوراً دون الحاجة لتحديث الصفحة بالكامل.

### استكشاف أخطاء أندرويد وتوفير البطارية (OEM Battery Troubleshooting)
- تميل بعض واجهات المصنعين العدوانية (Xiaomi MIUI/HyperOS, Oppo ColorOS, Realme UI, Huawei EMUI, Samsung OneUI, Vivo Funtouch) إلى قتل التطبيقات في الخلفية أو تأخير المنبهات الدقيقة وحظر البدء التلقائي.
- إذا فشل تسجيل موضوعات إشعارات التطبيق (`PushMessaging.updateSubscriptions`) أثناء انقطاع الشبكة، يُحفظ علم مؤقت على الجهاز (`pendingTopicSyncKey`) وتُعاد المحاولة تلقائيًا مرة واحدة فقط عند عودة الاتصال (`offline -> online`) دون حلقات إعادة مستمرة.
- عند شكوى المستخدمين من تأخر تذكيرات القداسات أو إشعارات قراءات القطمارس والآية اليومية:
  1. توجيه المستخدم لصفحة التشخيص ودليل تحسين البطارية داخل التطبيق: `/notifications/battery`.
  2. تعرض الصفحة فحصاً فورياً لـ: إذن الإشعارات (`POST_NOTIFICATIONS`)، إذن المنبهات الدقيقة (`SCHEDULE_EXACT_ALARM`)، استثناء توفير البطارية (Battery Optimization Exemption)، وحالة عمل مهمة التجديد الدورية (`WorkManager`).
  3. توفر الصفحة روابط مباشرة تفتح إعدادات النظام المخصصة لنوع الهاتف (Auto-start / Background Activity).

### محرك إرسال الإشعارات المجدولة (Cloudflare Worker & FCM Sender — ADR-059 / ADR-060)
- يعمل المحرك كـ Cloudflare Worker مجدول بثلاثة مؤقتات زمنية (3 Crons) في `wrangler.toml`:
  1. `*/15 * * * *` (Cron 1): فحص جدول الإشعارات المجدولة، إرسال تنبيهات المواسم اليومية (بمعرّف `nid` منفصل للتنبيه المسبق وتنبيه يوم البداية)، إرسال تذكيرات القداسات المستحقة لمتصفحات الويب باستخدام شروط FCM (`'web_rem_...' in topics && !('app_...' in topics)`), وفحص `meta/contact_rate.lastMsgId` داخل نفس قراءة `batchGetDocs` لإرسال تنبيه خالٍ من البيانات الشخصية إلى الخدّام (`admin_inbox_ar` / `admin_inbox_en`) عند وصول رسالة تواصل جديدة (`status == 'new'`) دون أي كتابة على `PUSH_KV` ودون تجاوز سقف 36 طلبًا فرعيًا، مع إعادة محاولة محدودة لأخطاء Firestore العابرة (`429`/`5xx`) ومهلة `AbortSignal` (`8000ms`). فشل تنبيه صندوق الوارد لا يمنع حفظ `sentLog`/`health`/`remindersSent`، ولا يُحدَّث `health.lastContactMsgId` إلا بعد نجاح إرسال اللغتين (أو إذا كانت الرسالة لا تحتاج تنبيهًا) حتى لا تُبتلع التنبيهات عند خطأ FCM أو نفاد الميزانية.
  2. `7,22,37,52 * * * *` (Cron 2): تفريغ طابور اشتراكات المتصفح (`push_queue`) وإضافتها أو حذفها من مواضيع FCM عبر Google IID REST (بتنفيذ `batchRemove` أولًا ثم `batchAdd` مع حفظ التقدم الجزئي عبر `commitWrites` إذا تجاوزت العمليات 20 عملية في الدورة)، وتحديث وثيقة `meta/push_topics`. أخطاء المهلة/الشبكة على IID تُعاد كأعطال عابرة (لا حذف نهائي للاشتراك)، وتنظيف `prevToken` يُحسب لصاحب عنصر الطابور ويُحفظ المتبقي في `prevCleanup` حتى يكتمل تدوير الرمز مع عشرات مواضيع التذكير دون حلقة `retryCounts`. عند فراغ الطابور، يحدّث السكربت حقلي `cronQueue.lastDrainAt` و `cronQueue.lastIdleAt` جزئيًا عبر `patchDoc` (`updateMask`) دون قراءة `batchGet` ودون مساس بقوائم المواضيع، كما يُمرّر أخطاء الكتابة إلى معالج أخطاء الـ Worker بدل إخفائها.
  3. `3 2,8,14,20 * * *` (Cron 3): مخطط تذكيرات الويب الذي يقرأ جدول القداسات والاجتماعات وأحداث اليوم كل 6 ساعات، ويستخرج المواضيع المستحقة للأيام القادمة مرتبة زمنيًا ويحفظها في `meta/push_plan` (مع تمرير أخطاء الكتابة عند تعذّر الحفظ)، ثم يحدّث لقطة سياق مساعد Android الشاملة (16 مصدرًا) في `PUSH_KV` تحت المفتاح `asst:grounding` (`ADR-159`).
- **نشر المحرك وذاكرة التخزين (KV Cache):**
  - يعتمد المحرك على مساحة تخزين `PUSH_KV` في Cloudflare لتخزين رمز الوصول المؤقت لـ Google OAuth2 (مستوى ثانٍ L2 بعد الذاكرة L1، ومفهرسًا بالبريد الإلكتروني لحساب الخدمة داخل الذاكرة)، مما يقلل من سك الرموز إلى مرة واحدة فقط في الساعة تقريبًا.
  - لنشر المحرك أو تحديثه: من جذر المستودع `npx wrangler deploy` (Worker `church-portal-push-sender`) — **ملاحظة:** تعديل ملفات `tool/*.js` أو `wrangler.toml` (بما في ذلك `GEMINI_FALLBACK_MODEL = "gemini-3.5-flash-lite"`) لا ينشر الـ Worker تلقائياً مع دمج الـ PR، بل يتطلب تشغيل `npx wrangler deploy` يدوياً من أحدث `main` بعد دمج `PR-24.7b` (بانتظار مراجعة ودمج المالك).
  - **مساعد Android** (خطة Workers المجانية، بدون Blaze وبدون Cloud Functions): أنشئ مفتاح Gemini مجاني من
    <https://aistudio.google.com/apikey> ثم `npx wrangler secret put GEMINI_API_KEY` (لا يُكتب المفتاح في git).
    بعد النشر انسخ عنوان الـ Worker وأضف `/assistant` في متغير GitHub `ASSISTANT_WORKER_URL`. بناء الـ APK التالي
    يمرّره للتطبيق. الويب يبقى على Firebase AI Logic و App Check كما هو.
- **أسرار المحرك (Worker Secrets):**
  - تُضبط في لوحة Cloudflare أو عبر أداة `wrangler secret put`:
    - `FIREBASE_PROJECT_ID`: معرف مشروع فايربيس (`asafra-church-portal`).
    - `FIREBASE_CLIENT_EMAIL`: البريد الإلكتروني لحساب الخدمة (Service Account).
    - `FIREBASE_PRIVATE_KEY`: المفتاح الخاص لحساب الخدمة بصيغة PEM (يبدأ بـ `-----BEGIN PRIVATE KEY-----`).
    - `SENTRY_DSN`: رابط Sentry لرصد أي أخطاء وقت التشغيل بدون جمع بيانات شخصية.
    - `SENTRY_CRON_MONITOR_ID`: معرف مراقبة دقات المحرك في Sentry Crons للإنذار عند تعطل المهام.
- **حدود واستهلاك الكوتا (Spark Quota Protection):**
  - يعتمد المحرك على استعلام REST `:batchGet` يقرأ وثيقتين فقط في كل ربع ساعة، بالإضافة إلى استعلام المواسم مرة واحدة عند منتصف الليل بتوقيت القاهرة (~197 قراءة فقط يوميًا).
  - يحدد المحرك سقف الإرسال بحد أقصى 16 إشعار FCM أو ≤ 25 طلبًا فرعيًا لكل تشغيل.
  - لا يوجد مسار `POST /trigger` لإرسال الإشعارات. المسار العام لأسئلة تطبيق Android هو `POST /assistant` (بسقف يومي على `PUSH_KV`، ويقرأ لقطة السياق المحسوبة مسبقًا `asst:grounding` من `PUSH_KV` دون أي استعلامات Firestore وقت الطلب — `ADR-159`)، ويوجد مسار إداري `POST /assistant/refresh` محمي برمز Firebase ID ومستند `admins/{uid}` النشط مع مهلة تبريد 60 ثانية وقفل تزامن يمنع تشغيل تحديثين معًا لإعادة بناء لقطة `asst:grounding` فورًا عند الحاجة. يحمي المحرك حصة الكتابة اليومية (`1,000` كتابة/يوم) عبر التحقق الصارم من صيغة `kid` قبل جلب مفاتيح Google JWKS، وقصر الجلب المسبق قبل التحقق من الهوية على `asst:jwks` فقط (تُؤجَّل قراءة الجسم وتجزئة IP وقراءة `asst:<day>` و`asst:grounding` لما بعد نجاح التحقق)، وحجز حصة الـ isolate متزامنًا مع دمج تصاعدي (`monotonic`) قبل الكتابة في `PUSH_KV` في مساري `POST /assistant` (مع احتساب محاولات `safety_blocked` والاستدعاءات الفاشلة للـ upstream) و`POST /push-queue` (مع التراجع عند عدم الإدراج دون إضافة مصادقة Firebase Auth)، وإرسال ترويسة `If-None-Match` مع تخطي الكتابة في `asst:jwks` عند عدم تغيّر المفاتيح (`304 Not Modified` أو تطابق البصمة)، واحترام مهلة التبريد (`fetchedAtMs`) حتى في النسخ الباردة الجديدة. وعند تعذّر القراءة أو الكتابة في `PUSH_KV` (مثل خطأ حصة `429`) ينتقل حساب الحصة تلقائيًا إلى ذاكرة احتياطية مؤقتة دون إرجاع `HTTP 500` مع إرسال تنبيه خالٍ من البيانات الشخصية إلى Sentry (`section: assistant_quota` — `ADR-154`). وتُنقّح رسائل Sentry وسجلات `console.error` (`tool/worker_sentry.js`، `ADR-034`) من معاملات الروابط (`?query`/`#fragment`) ومفاتيح `AIza...` والرموز الطويلة والأسرار المسمّاة وأرقام الهواتف (7+ أرقام عربية/فارسية/لاتينية) وعناوين IPv4/IPv6 مع التحقق من وجود `SENTRY_DSN` قبل تفعيل فترة التبريد.
- **المسار الاحتياطي اليدوي في GitHub Actions (`.github/workflows/push-sender.yml`):**
  - مسار يُشغَّل يدويًا فقط (`workflow_dispatch`) من GitHub ← Actions ← **Push Sender (Manual Fallback)** لتشغيل `node tool/push_sender.js` على Node 22. لا يوجد cron على هذا المسار، ولا تُستخدم جدولة الـ Worker لتجربة الإرسال.
  - **السر المطلوب:** `FIREBASE_SERVICE_ACCOUNT` (JSON) في GitHub Secrets. بدونه يفشل التشغيل. هذا غير سر النشر `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL`. اختياري: `SENTRY_CRONS_URL`.
  - المدخلات: **Branch** (للتجربة: `main`) · **dry_run** (الافتراضي `true` = محاكاة بلا إرسال) · **topic_override** (اختياري؛ إن وُجد يجب أن يطابق `test_[a-z0-9_]{3,20}`، مثل `test_kerollos1`).
  - عندما `dry_run: false` و`topic_override` موضوع تجربة صالح، يسلك السكربت مسارًا معزولًا: يرسل حمولة عربية ثابتة («تجربة» / «هذا إشعار تجريبي. لن يصل لغير أجهزة التجربة.»، الرابط `/notifications`) إلى ذلك الموضوع فقط، **بدون** تعديل صفوف الإعلانات في Firestore. المسار العام للمشتركين لا يُحوَّل إلى موضوع التجربة.
  - `dry_run: true` لا يرسل شيئًا ولا يسكّ رموزًا.

### تسجيل أجهزة التجربة على `test_*` (مرحلة 1)
- الاسم يجب أن يطابق `test_[a-z0-9_]{3,20}` (حروف إنجليزية صغيرة أو أرقام أو `_`). يمكن كتابة `kerollos1` أو `test_kerollos1` — الاثنان يُوحَّدان.
- **أندرويد (يلزم APK 1.0.6 أو أحدث؛ 1.0.5 لا يدعم التسجيل):** إذا كان «تشغيل الإشعارات» مقفولًا يختفي عنصر الإشعارات من القائمة. افتح القائمة الجانبية ← ضغطة مطوّلة على ختم الكنيسة ← ضغطة مطوّلة على رسالة الصفحة الفارغة أو على عنوان «إشعارات وتنبيهات الكنيسة» ← اكتب الاسم ← «اشتراك». الاشتراك على أندرويد فوري. الإصدار 1.0.6 منشور رسميًا (`pubspec.yaml` على `1.0.6+7`، arm64 versionCode `2007` / arm32 `1007`، ووسم `apk-v1.0.6`).
- **الويب / PWA:** بعد نشر Firebase (Hosting + قواعد) و`npx wrangler deploy` من أحدث `main` (مع الإبقاء على `[observability]` في `wrangler.toml`)، افتح `/notifications` ← نفس الضغطة المطوّلة ← «اشتراك». الاشتراك ليس فوريًا: استنى دورة تفريغ الطابور (`7,22,37,52 * * * *`، حتى نحو 15 دقيقة). نسخة الـ Worker وقت الإطلاق: `8e1393f7` (نشرها المالك).
- بعد نجاح التسجيل: شغّل Push Sender على `main` بـ `dry_run: false` و`topic_override` المطابق. في السجل يُتوقع `status: "success"` و`fcmSends: 1`. للتنظيف: نفس الضغطة المطوّلة ← «إلغاء الاشتراك».
- **لا تشغّلوا** مسار التجربة عبر جدولة إعلان «تجربة» للعامة، ولا تعتمدوا على cron الـ Worker لهذه التجربة.

### إيقاف الطوارئ (Kill switch)
- `/admin` ← **الإعلانات والإشعارات** ← أوقفوا **«تشغيل الإشعارات»** ← **«حفظ الإعدادات»**.
- يوقف فورًا اشتراكات العملاء الجديدة وإرسال الـ Worker المجدول (cron) بلا نشر كود.
- لا يوقف تشغيلًا جاريًا لـ `topic_override` في GitHub Actions؛ بعد التجربة ببساطة لا تعيدوا تشغيل الـ workflow.

### اختبارات التكامل لوضع عدم الاتصال محليًا (`integration_test/offline_test.dart`)
- لا يعمل اختبار `integration_test/offline_test.dart` داخل `flutter test` العادي ولا في مسار CI للوحدات لأنه يحتاج إلى جهاز أو متصفح ومحاكي Firestore. لتشغيله محليًا (بوجود Java 21+ لحزمة `firebase-tools ^15`):
```bash
npm install --prefix tool && npm ci --prefix tool/rules_test
npx firebase-tools emulators:exec --only firestore --project demo-church-portal --config firebase.json \
  "node tool/seed_firestore.js --project demo-church-portal && flutter test integration_test/offline_test.dart -d windows"   # or -d macos / an Android emulator
```
- أو استخدم المسار المباشر `./tool/rules_test/node_modules/.bin/firebase` (`tool\rules_test\node_modules\.bin\firebase` على Windows). يضبط `emulators:exec` المتغير `FIRESTORE_EMULATOR_HOST` تلقائيًا فيعمل الأمر كما هو على Windows وmacOS وLinux.
- وعلى محاكي أندرويد (مثل `emulator-5554`) أضف `--dart-define=FIRESTORE_EMULATOR_HOST=10.0.2.2` (انظر [`integration_test/README.md`](../integration_test/README.md)).

## 7. مهام تشغيلية مفتوحة (ملخص)

- إضافة سر `SENTRY_AUTH_TOKEN` في GitHub Secrets لتفعيل رفع source maps للويب ورموز Android إلى Sentry (مسارات CI وحذف `.map` جاهزة منذ `ADR-150`).
- في Sentry: إيقاف تخزين IP وتفعيل مُنقّيات الخادم.
- توقيع release و Play Integrity لتطبيق Android.
- حد من جهة الخادم للمساعد.
- مراجعين مطلوبين لبيئة `production` في GitHub.
- القائمة الكاملة: [`docs/memory-bank/11-open-tasks.md`](../docs/memory-bank/11-open-tasks.md).
- بعد دمج تغييرات التبرعات المصنّفة (`ADR-228` / `ADR-229`)، ينشر المالك قواعد Firestore (`firebase deploy --only firestore:rules`) ثم يضيف جهات التبرع وأرقام التحويل من `/admin` ← **الإعدادات (للمالك) ← التبرعات** (البذور لا تحتوي على أي أرقام تبرعات).
- **خطوة تنظيف اختيارية بعد نشر قواعد `PR-24.6` (`firestore.rules`):** تقبل القواعد الجديدة المستندات القديمة في `media/{mediaId}` التي ما زالت بدون حقل `refs` أو بقيمة `refs: null` (غير المرتبطة بالتبرعات) دون قفل لوحة التحكم، بينما تمنع المحررين من حذفها أو تعديل بايتاتها. يمكن للمالك — اختياريًا عند الحاجة — فتح **متقدم** ← **تنظيف الصور غير المستخدمة**، ثم الضغط على **فحص الصور**، ثم الضغط على **تحديث روابط الصور** عند ظهوره (لأن الفحص وحده لا يحفظ `refs`) لإكمال إصلاح الروابط على تلك المستندات القديمة.


