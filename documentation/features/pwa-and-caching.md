# تطبيق الويب (PWA) والتخزين المؤقت وتبصيم خطوط الأيقونات

## ماذا تقدم للزائر

- يمكن إضافة الموقع للشاشة الرئيسية للهاتف («إضافة إلى الشاشة الرئيسية») فيفتح كتطبيق مستقل بأيقونة ختم الكنيسة
  واسم «كنيسة مكسيموس ودوماديوس».
- شاشة بداية بلوحة الواجهة واسم الكنيسة أثناء التحميل (ADR-037، انظر [performance-pagespeed.md](performance-pagespeed.md))، ورسالة واضحة إذا فشل التحميل.
- بعد كل نشر جديد يرى الزائر النسخة الجديدة دون الحاجة لمسح ذاكرة المتصفح.

## التحكم من لوحة التحكم

لا شيء؛ كلها إعدادات بناء ونشر.

## كيف تعمل تقنيًا

- `web/manifest.json`: الاسم، `display: standalone`، الألوان، الأيقونات العادية و maskable (192/512). كل الأيقونات تُولَّد
  من الختم بـ `tool/gen_branding.sh`.
- **الخطوط مدمجة** في التطبيق (`assets/fonts/`: IBM Plex Sans Arabic مسجّل تحت عائلة `Roboto` لتفادي طلب `fonts.gstatic.com` أو التنزيل المكرر، Lalezar، Aref Ruqaa — رخصة SIL OFL)، بدون تحميل من Google Fonts. منذ `ADR-128` أُزيلت وسوم `<link rel="preload" as="font">` وقواعد `@font-face` من `web/index.html`؛ وبدلًا منها يُجلب `Lalezar-Regular.ttf` مرة واحدة عبر `FontFace` (لشاشة `#splash h1`) ويُمرَّر نفس الـ `ArrayBuffer` لمرة واحدة لـ `window.fetch` الخاص بـ CanvasKit منعًا لتنزيل ملفات `.ttf` مرتين.
- **ترويسات الاستضافة** (`firebase.json`): الصفحات و`index.html` و`flutter_bootstrap.js` و`FontManifest.json` بـ `no-cache, max-age=0, must-revalidate` أو `no-cache` (تُفحص مع الخادم عند كل طلب شبكة بينما يسمح `max-age=0, must-revalidate` لـ `bfcache` بالاستعادة دون طلب — `ADR-122`)، والصور والخطوط و`canvaskit` تُخزَّن **7 أيام**. أما الحزمة الرئيسية المُبصَّمة `/main.*.dart.js` فتُخزَّن بشكل دائم (`public, max-age=31536000, immutable`) دون إعادة تحميل للزائر العائد، بينما تبقى ملفات `main.dart.js_*.part.js` والنسخة غير المبصّمة `main.dart.@(js|mjs|wasm)` على `no-cache`. وتستبعد الاستضافة ملفات الاختبار (`**/*.test.mjs`) وملفات `**/README.md`. إعادة التوجيه إلى `index.html` للمسارات التي بلا امتداد (ولمسارات الأقسام والصفحات وصفحات التفاصيل)، أما الروابط التي تنتهي بامتداد ملف (مثل `.json` أو `.map`) ولا يوجد لها ملف فترجع 404.
- **الاستضافة الموازية على Cloudflare Pages (`ADR-234`)**: الأداة `tool/gen_cf_headers.mjs` تولّد `build/web/_headers` من نفس قواعد `firebase.json` مع مراعاة صيغة Cloudflare (نجمة واحدة في المسار، وفصل `Cache-Control` بـ `! Cache-Control` قبل القيمة الجديدة حتى لا تلتصق القيم). قبل الرفع تُحذف الملفات غير العامة من `build/web` لأن Pages لا يقرأ `.assetsignore`، ويُمنع وجود `404.html` حتى تعمل مسارات التطبيق وصفحات OG.
- **تبصيم الحزمة الرئيسية (PR 6G، ADR-088، ADR-122)**: الأداة `tool/fingerprint_web_bundle.py` (تعمل في `ci.yml` و`deploy.yml` بعد البناء) تعيد تسمية `main.dart.js` و`main.dart.js.map` فقط إلى `main.<sha256[:12]>.dart.js` (و`.map`) وتحدّث `flutter_bootstrap.js` و`sourceMappingURL` وتضيف وسم `<link rel="preload" ... fetchpriority="high">` لحزمة `main.<hash>.dart.js` داخل صفحات `.html`، مع إبقاء ملفات `main.dart.js_*.part.js` كما هي لأن أسماءها مدمجة داخل `main.dart.js`.
- **تبصيم خطوط الأيقونات (PR #23)**: Flutter يقلّص خط الأيقونات `MaterialIcons-Regular.otf` (و `CupertinoIcons.ttf`)
  للأيقونات المستخدمة فقط ويكتبه **بنفس الاسم** كل بناء؛ مع تخزين 7 أيام كانت الهواتف تحتفظ بنسخة قديمة فتظهر الأيقونات
  الجديدة فارغة. الأداة `tool/fingerprint_icon_fonts.py` تعيد تسمية كل خط إلى `<name>.<sha256[:12]>.<ext>` وتحدّث
  `assets/FontManifest.json`، فيتغير الرابط مع كل تغيير. تعمل في `ci.yml` و `deploy.yml` بعد `flutter build web`.
- `/admin` و `/ask` والصفحات الفرعية العامة على الويب (`router_pages_web.dart`، `ADR-123`) ملفات JavaScript منفصلة (deferred) لا يحمّلها الزائر عند فتح الصفحة الرئيسية `/`.
- عامل الخدمة (service worker) الذي يولّده Flutter حاليًا هو عامل «تنظيف» يلغي تسجيل نفسه (Flutter أوقف دعمه)، لذلك
  **لا يوجد عمل دون اتصال** بالمعنى الكامل؛ الذي يعمل دون اتصال هو المحتوى المدمج الاحتياطي وذاكرة Firestore المحلية، بالإضافة إلى **مخزن القراءات المشترك (`readingsStoreProvider` — `ADR-168`)** الذي يحتفظ بذاكرة القراءات أثناء التنقل بين الصفحات، ويفشل فورًا دون انتظار شبكة عند انقطاع الاتصال مع إظهار زر «العودة إلى اليوم» بجانب «إعادة المحاولة»، ويجلب مسبقًا 3 أيام بتوقيت القاهرة (اليوم وحتى يومين لاحقين) مرة واحدة يوميًا على الويب وiOS بعد استقرار الصفحة (`ContentReady.whenIdle`) مع تنظيف الأيام الأقدم من الأمس تلقائيًا (مع إبقاء مهمة WorkManager لـ 11 يومًا على أندرويد كما هي).

## الحدود والمشاكل المعروفة

- لا توجد نافذة «تثبيت التطبيق» مخصصة (الـ manifest فقط).
- الخطوط غير مقلّصة (subset) — حجمها كامل.
- لا توجد ميزانية أداء (Lighthouse) في CI (نتائج PageSpeed في [performance-pagespeed.md](performance-pagespeed.md)).
