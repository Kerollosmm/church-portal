# سرعة الموقع ونتائج PageSpeed (ADR-037)

## ماذا تقدم للزائر

- **شاشة تحميل كنسية (PR #35، ADR-044)**: أول ما يفتح الزائر الموقع يرى على خلفية ورقية دافئة ختم الكنيسة بنبض هادئ،
  واسم الكنيسة بخط «Lalezar» باللون العنابي، وشريط تحميل ذهبي رفيع يلمع. قارئ الشاشة يسمع «جارٍ التحميل…».
- **تلاشٍ ناعم مع وصول البيانات**: تبقى هذه الشاشة حتى تصل أول بيانات حقيقية (`app-content-ready`، منذ PR #30) وتُرسم،
  ثم تتلاشى خلال 0.6 ثانية وتُحذف من الصفحة؛ وحدّها الأقصى 9 ثوانٍ بعد أول إطار من Flutter.
- **ملاحظة**: الشاشة صفحة HTML ثابتة فلا تعرف ثيم المناسبة؛ في أسبوع الآلام تظهر فاتحة ثم يتحول الموقع للون الداكن.
- **دعم تقليل الحركة (Reduced Motion)**: تحترم الشاشة إعداد الزائر لتقليل الحركة؛ حيث تتوقف حركات النبض والوميض ويثبت شريط التحميل دون أي حركة مشتتة.
- **سطح المكتب**: السحب الذهبية المتحركة وأشعة الضوء والفيديو باقية (طلب صاحب الموقع رفض تجميد الحركة في PR #28
  على الشاشات الواسعة)، وتُحرَّك بالمتصفح نفسه (CSS) فلا ترهق المعالج.
- **الهاتف (ADR-068)**: لا فيديو ولا سحب ولا أشعة. صورة الـposter الثابتة فقط، حتى يفتح الموقع ويتمّر بسرعة.
- لا يُحمَّل **reCAPTCHA** (حوالي 700 كيلوبايت) في الصفحات العامة؛ يُحمَّل فقط عندما يفتح الزائر «اسأل الكنيسة».
- ملف `llms.txt` يصف الموقع وصفحاته لمساعدات الذكاء الاصطناعي ومحركات البحث.

## التحكم من لوحة التحكم

لا شيء جديد. مفتاح «حركة الواجهة والفيديو» (`heroMotion`) ما زال يوقف الحركة كلها كما كان.

## كيف تعمل تقنيًا

- **طبقة الحركة والفيديو على الويب** (`lib/ui/widgets/hero_ambient_web.dart` و`lib/ui/widgets/hero_video_web.dart`، `ADR-037` / `ADR-128`): ترسم `HeroAmbientLayer` شريط السحب الثلاثي (`clouds.webp`) على عنصر `<canvas class="hk-haze">` وتُحرّكه بـ CSS `transform` (دون عناصر `div.hk-tile` أو CSS `background-image`)، وتُرسم الأشعة الأربعة عشر مرة واحدة لكل مقاس على لوحات `canvas` بمراحل تلألؤ مختلفة ويُنتقل بينها بتلاشي الشفافية (`CSS opacity`). كما ترسم `HeroVideo` إطارات `assets/video/hero_clouds.mp4` على `<canvas class="hk-video">` من عنصر `HTMLVideoElement` خارج شجرة الـ DOM (بنحو 30 إطارًا في الثانية عبر `_minFrameIntervalMs = 32`) حتى لا يلتقط المتصفح الإطار الأول للفيديو أو السحب بعد اختفاء `#splash` كعنصر LCP على سطح المكتب. الشكل الهندسي والألوان والدورات (60 ثانية، والتلألؤ 8 مرات في الدورة) مشتركة مع رسّام Flutter
  في `hero_ambient_spec.dart`، والطبقة تتوقف عندما تخرج الواجهة من الشاشة (`hk-paused`) وتأخذ فلتر ألوان الثيم. على الهاتف
  (أندرويد وiOS وعرض أقل من 600) لا تُبنى الطبقة ولا الفيديو (ADR-068). في الاختبارات تبقى الرسومات في Flutter.
- **App Check عند الطلب** (`lib/data/app_check_providers.dart` و `lib/data/firebase_bootstrap.dart`): لم يعد يُفعَّل عند بدء التشغيل؛ `ensureAppCheckActivated()`
  تُستدعى عند أول استخدام للمساعد من حزمة `/ask` المؤجلة، بينما يكتفي الإقلاع العام بفحص `isAppCheckConfigured` دون سحب حزمة `firebase_app_check`. ظهور المساعد ما زال مشروطًا بأن App Check مُعدّ في هذا البناء.
  منذ PR #39 (ADR-046): مكتبة FlutterFire تحفظ مزوّد reCAPTCHA في `localStorage` بعد زيارة `/ask` وتعيد تفعيله في كل تحميل
  لاحق (≈700 ك.ب في كل صفحة). سكربت `boot-prefs` في `web/index.html` يحذف مفاتيح `FlutterFire-[DEFAULT]-recaptcha*`
  قبل تشغيل Firebase، فلا يُحمَّل reCAPTCHA إلا في `/ask`.
- **شاشة البداية الكنسية** في `web/index.html` (أُعيد تصميمها في PR #35، ADR-044):
  - خلفية ورقية دافئة `#FBF3E4` (نفس `background_color` في `manifest.json`).
  - ختم الكنيسة `assets/assets/branding/seal.png` (نفس ملف الختم داخل التطبيق، `384x384` بحجم `27,287 B` / `26.6 KiB`، يُحمَّل مرة واحدة؛ أُبقي دون تغيير بعد تقييمه في `ADR-128` لأن الضغط غير الفاقد وفّر `12 B` فقط والتصغير إلى `208x208` وفّر `~14.5 KiB` أقل من حد `15 KiB` مع إضعاف حدة شاشات `3x` لـ `ChurchSeal`/`SealTab`) بحجم 104×104
    بكسل، بنص بديل فارغ لأن الاسم بعده مباشرة، مع نبض هادئ `pulse` (تكبير فقط، 2.6 ثانية) وظل ذهبي ثابت.
  - اسم الكنيسة يتوسط الشاشة بخط `Lalezar` بحجم 28 بكسل (36 بكسل من 600 بكسل، 42 بكسل من 900 بكسل) ولون عناب كنسي `#6E1C1C` وظل خفيف. يجلب سكربت مدمج في `web/index.html` خط `Lalezar-Regular.ttf` مرة واحدة ويسجّله عبر `FontFace` (بينما يستخدم متن `#splash` خط النظام `system-ui`) ثم يسلّم نفس الـ `ArrayBuffer` لمرة واحدة لـ `window.fetch` الخاص بـ CanvasKit (بحد زمني 30 ثانية) دون `<link rel="preload" as="font">` أو `@font-face` لتجنب التحميل المكرر (`ADR-128`).
  - مسار تحميل دائري الحواف `.progress-track` (220×4 بكسل) مع شريط وميض ذهبي `.progress-bar` بحركة `shimmer` (1.8 ثانية).
  - **الأداء**: نبض الختم ولمعان الشريط بـ `transform` فقط، والتلاشي في النهاية بـ `opacity` (كلاهما يحرّكه المتصفح دون إعادة رسم على الخيط الرئيسي)، والاختبار
    `test/pagespeed_test.dart` يمنع تحريك `left` أو `filter` أو `width`. صورتا الواجهة `hero_poster*.webp` ما زالتا
    محمّلتين مسبقًا (مع إزالة `fetchpriority="high"` من صورة الـ `<img>` المخفية وإعطائها لسكربت `flutter_bootstrap.js`) لترسمها واجهة Flutter من الذاكرة.
  - نص مخفي بصريًا `role="status"` «جارٍ التحميل…» لقارئات الشاشة.
  - تلاشٍ ناعم `opacity 0.6s cubic-bezier(0.4, 0.0, 0.2, 1)`؛ وعند استدعاء `splashDone()` تُضاف الفئة `gone` ثم يُحذف العنصر `#splash` بالكامل من شجرة الـ DOM.
  - عند أول إطار من Flutter (`flutter-first-frame`) تُضاف الفئة `passthrough` فيصبح `#splash` بـ `pointer-events: none`: تبقى الشاشة ظاهرة حتى يظهر المحتوى لكنها لا تمنع النقرات.
  - تبقى الشاشة حتى الحدث `app-content-ready` الذي يرسله التطبيق (`lib/core/content_ready.dart`) بعد إطارين من جاهزية الإعدادات والمفاتيح (`contentReadyProvider` / `firstContentArrived` في `lib/state/providers.dart`: `settings/church` و `settings/features` عبر `featuresReadyProvider` دون انتظار قراءة ملف آيات اليوم `dailyVersesProvider` — ADR-088)، وبحد أقصى 9 ثوانٍ بعد `flutter-first-frame`.
  - يضيف `web/index.html` روابط `preconnect` لـ `www.gstatic.com` و `firestore.googleapis.com` وتحميلًا مسبقًا (`modulepreload`) لملفي `firebase-app.js` و `firebase-firestore-pipelines.js` المثبتين على نسخة `firebase_core_web` (دون `firebase-auth.js` أو `firebase-app-check.js` غير المستخدمين على الصفحات العامة، ودون تحميل مسبق لملف `daily_verses.json`) مع أولوية تحميل مرتفعة (`fetchpriority="high"`) لسكربت `flutter_bootstrap.js`.
  - الأداة `tool/fingerprint_web_bundle.py` تبصّم `main.dart.js` إلى `main.<hash>.dart.js` (`immutable` في `firebase.json`) لتفادي إعادة تحميل الحزمة للزوار العائدين.
  - دعم تقليل الحركة: `@media (prefers-reduced-motion: reduce)` يوقف التحريك تمامًا ويملأ شريط التحميل باللون الذهبي الثابت.
  - مسار الفشل: تستبدل دالة `splashFailed()` في `web/index.html` شريط التحميل برسالة خطأ ورابط إعادة المحاولة باللون `#6E1C1C` في حالتين فقط: فشل تحميل سكربت الإقلاع (`flutter_bootstrap.js` أو خطأ تحميل عنصر `<script>`)، أو عدم رسم Flutter أي إطار خلال 30 ثانية. لا تعالج أخطاء التشغيل الأخرى.
- **تأخير الفيديو والحركة حتى يهدأ المتصفح (PR #30) وتجميد مؤقتات الإقلاع المخفية خلف شاشة البداية (`ADR-129`)**: مصدر فيديو الواجهة وطبقة السحب والأشعة (CSS) لا تبدأ إلا بعد
  اختفاء الشاشة وعند `requestIdleCallback` (`ContentReady.whenIdle`: بعد `ContentReady.signal()` ثم `600 ms` لتلاشي `#splash` ثم مهلة حتى ثانيتين عند `requestIdleCallback` أو مؤقت أمان `2.5 s`؛ أي حتى ~`11.6 s`–`12.1 s` من أول استخدام إذا انتهت مهلة `ContentReady.maxWait` البالغة 9 ثوانٍ، وتقارب `9.6 s` عند غياب `requestIdleCallback`)، ثم تظهر
  بتلاشٍ. وكذلك على الويب تبقى مؤقتات `HeroStage` (`_clock`) و`_PulseDot` ثابتة حتى `ContentReady.whenIdle` (دون تشغيل تأثير التكبير أصلًا إذا كان الفيديو يعمل)، في حين تبقى `SkeletonBox` ومؤشر التحميل `BootSafeSpinner` (في `FeatureGate` و`DeferredLoader`) ثابتةً حتى إشارة `ContentReady.whenSignalled` (`app-content-ready`، المحكومة بالحد المطلق `ContentReady.maxWait` = 9 ثوانٍ موازيًا لمهلة `#splash`) بحيث لا تُرسم إطارات تحريك مخفية خلف `#splash` (مع بقاء سلوك تطبيق الهاتف كما هو)، والشكل النهائي للواجهة لم يتغير (وقد سجّل القياس المحلي لـ `ADR-128` العنصر `div#splash > h1` كعنصر LCP). الخَتْم `seal.png` صُغّر من 178
  إلى 27 كيلوبايت (لوحة 256 لونًا في `tool/gen_branding.sh`).
- **حراسة حزم الويب والتحميل المؤجل (ADR-061، ADR-077، ADR-091، ADR-123)**:
  - عزل 20 وحدة ثانوية بالكامل كأجزاء مؤجلة (`.part.js`) لا تُحمَّل إلا عند الحاجة (`admin_page`, `admin_repository`, `admin_strings`, `about_page`, `activities_page`, `assistant_page`, `app_check_providers`, `contact_page`, `custom_page`, `education_page`, `item_detail_page`, `mass_schedule_page`, `notifications_page`, `public_services_page`, `readings_page`, `search_page`, `notification_health_page`, `apk_install_guide`, `web_push_repository`, `reminder_sheet`) عبر `router_pages_web.dart` على الويب، مع حظر تسرب 13 مصدرًا إلى الحزمة الرئيسية (`data/latest_10y.dart`, `ui/widgets/update_banner_io.dart`, `data/url_image_cache_io.dart`, `core/connectivity_env_io.dart`, `core/share_io.dart`, `connectivity_plus` باستثناء موصلات الويب التلقائية, `firebase_auth-`, `firebase_app_check-`, `generated_widgets_localizations.dart`, `generated_date_localizations.dart`, `generated_cupertino_localizations.dart`, `firebase_ai`, `domain/assistant_context.dart`).
  - تعتمد `CairoTime` على بيانات `Africa/Cairo` المولّدة (`lib/domain/cairo_tzdata.dart` عبر `tool/gen_cairo_tz.dart`) بدل كل مناطق العالم، وتعمل الواجهة العامة بمخزن صور للقراءة فقط (`ReadOnlyMediaRepository`) وبدائل ويب خفيفة لشريط تحديث الأندرويد (`update_banner_stub.dart`) وكاش صور الروابط (`url_image_cache_stub.dart`).
  - أداة الفحص `tool/check_web_bundle.mjs` في `ci.yml` (بنسخة Flutter المثبتة `3.50.0`) تتحقق آليًا من خرائط المصدر `main(.<hash>)?.dart.js.map` بعد `tool/fingerprint_web_bundle.py` وتلزم الحزمة بحد أقصى `gzip -9 <= 1,162,000 B` (الأساس في CI على لينكس بـ Flutter `3.50.0`: `1,151,013 B` مع فائض أمان `+10,987 B`).
  - **تقليص اللغات وتأجيل المسارات الفرعية (`ADR-123` / P2):** حصر `appLocalizationsDelegates` (`lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`) في العربية `ar` والإنجليزية `en` فقط بدلًا من ~80 لغة في `GlobalMaterialLocalizations.delegates`، وفصل صفحات المسارات الفرعية العامة عن `main.dart.js` عبر `router_pages_web.dart` (`HomePage` وحدها في الحزمة الأولية، بينما يستخدم التطبيق والاختبارات `router_pages_stub.dart` مع `DeferredLoader(..., immediate: true)`).
  - **تحسين الإطار الأول والصور والتمرير (`ADR-124` / P3):** ضغط صور المحطات التاريخية `web/media/milestones/*.webp` عبر `tool/recompress_milestones.py` (`<= 960px` و`<= 90 ك.ب` بنفس الأسماء)، وفك تشفير صور المحتوى بمقاس العرض (`coverCacheSize` / `CoverResizeImage` في `ItemImage` لحماية الصور العرضية والطولية من التغبيش، و`cacheWidth` في `MediaImageView` و`FittedCover`)، ومنع تحميل لوحات القديسين المدمجة فوق صور الإدارة المرفوعة في `_PatronsTeaser` مع حشوة اتجاهية `EdgeInsetsDirectional`، وتخزين نتائج حسابات الأعياد والغروب (`copticFeastsOn` و`sunsetUtc`) مؤقتًا لكل يوم، وتأجيل تحميل طبقات الواجهة المكتبية (`HeroStage`) لما بعد `ContentReady.whenIdle` على الويب، وعزل رسم نقطة البث المباشر `_PulseDot` بـ `RepaintBoundary`.
  - **تأجيل سكربت Firebase Auth على الويب (`ADR-125` / P5):** رغم وجود كود `/admin` في حزمة مؤجلة، كان تسجيل `firebase_auth_web` التلقائي يجعل `Firebase.initializeApp()` يحمّل `firebase-auth.js` و`__/auth/iframe.js` و`gapi_iframes` على الصفحات العامة. تم تعديل `web/index.html` ليضبط `window.flutterfire_ignore_scripts = ['messaging', 'auth']`، وأُضيف الحارس `isDeferredAuthInitFailure(...)` في `lib/data/firebase_bootstrap.dart` (`firebase_bootstrap_auth_web.dart` / `firebase_bootstrap_auth_stub.dart`) للتحقق من أخطاء واجهة Auth تحديدًا حتى يستمر Firestore بالعمل طبيعيًا عند تجاهل Auth في الإقلاع دون إخفاء أخطاء App Check أو التخزين. وعند دخول المشرف إلى `/admin` ينتظر `adminAuthLoadedProvider` (`autoDispose`) دالة `ensureFirebaseAuthLoaded()` (`lib/data/auth_loader.dart` عبر `importModule` بمهلة 10 ثوانٍ وتفريغ الكاش وإضافة `?retry=N` عند إعادة المحاولة لتجاوز أي طلب سابق معلّق أو مرفوض في خريطة وحدات المتصفح) لتحميل `firebase-auth.js` (`firebase_auth`) مرة واحدة قبل إنشاء `FirebaseAuth.instance` في `adminRepositoryProvider` (مع مؤشر تحميل أثناء الانتظار وشاشة `ErrorState` مع زر «إعادة المحاولة» عند فشل التحميل، واختبارات `test/perf_p5_test.dart` واختبار المتصفح الفعلي `web/auth_loader.test.mjs`).
  - **إلغاء طلبات `fonts.gstatic.com` ومنع تكرار `.ttf` وتأجيل `daily_verses.json` (`ADR-126` / `ADR-128`، محدث في `ADR-230`):** أُضيف `fontFamily: AppFonts.body` في `ActionChipButton` (`lib/ui/widgets/cards.dart`)، وفي `ADR-128` ضُبط `AppFonts.body = 'Roboto'` (`lib/core/theme.dart`) مع إبقاء عائلة `Roboto` وحدها في `pubspec.yaml` (حذف عائلة `Plex` المكررة) لملفات `IBMPlexSansArabic-Regular.ttf` و`IBMPlexSansArabic-Bold.ttf` (`weight: 700`) مع حارس `duplicateAssets` في `verifyFontManifest` (`tool/check_web_bundle.mjs`)، كما استُبدل التحميل المسبق `@font-face`/`<link rel="preload" as="font">` في `web/index.html` بجلب واحد لـ `Lalezar-Regular.ttf` عبر `FontFace` وتسليم الكاش لـ `window.fetch`؛ مما منع طلبات `fonts.gstatic.com` والتنزيلات المكررة لملفات `.ttf` مع بقاء الخطوط الكاملة لحفظ التشكيل والربط العربي. كما أُجِّل `dailyVersesProvider` (`lib/state/providers.dart`) خلف `dailyVersesIdleGateProvider` (`ContentReady.whenIdle` على الويب) حتى يُحمَّل ملف `assets/verses/daily_verses.json` (`142,371 B` / `~139 KB` خام و`40,555 B` مضغوطًا بـ gzip-9 بعد `ADR-230`؛ قياس تاريخي قبل ذلك في `ADR-128`: `162.6 KB`) في الحالة المعتادة بعد `app-content-ready` وخمول المتصفح؛ فإن لم تصل إشارة `app-content-ready` خلال **9 ثوانٍ** من أول وصول للبوابة (`ContentReady.maxWait`، موازيًا لمهلة إخفاء `#splash` في `web/index.html`) يطلق المؤقت `ContentReady.signal()` (فينبعث `app-content-ready` ثم ينتظر `afterIdle`) حتى لا يتعطل تحميل الآيات أو تبقى المؤشرات ثابتة بعد اختفاء شاشة البداية. وأثناء الانتظار يحتفظ `HeroVerse` بمساحة `88 px` (`HeroVerse._loadingSlot`، `Key('heroVerseLoading')`، مع احتمال تمدد الآيات الطويلة على الشاشات الضيقة بعد التحميل)، وتعرض `ReadingsPage` الآية الثابتة فورًا أو مؤشر تحميل أثناء انتظار `seasonsProvider` أو `dailyVersesProvider`. أما `web/icons/Icon-192.png` (أيقونة PWA في `web/manifest.json`) فقد بقي تاريخيًا في `ADR-128` بحجم `57,431 B` عند الاكتفاء بالضغط غير الفاقد (`-952 B` فقط)، ثم جرى ضغطه لاحقًا في `ADR-230` إلى PNG مفهرس بـ 8 بت (`10,988 B`) مع بقية أيقونات الويب الخمس داخل `tool/gen_branding.sh` (انظر `ADR-230` للتفاصيل الكاملة وتقليص الأصول الثابتة بمقدار `729,406 B`).
  - **تخفيف شجرة الدلالات أثناء التمرير (`ADR-127`):** إبقاء `ensureWebSemantics()` مفعّلة مع استبعاد العناصر الزخرفية والأيقونات التزيينية وبدائل الصور غير المرفوعة (`ExcludeSemantics`)، والحفاظ على التسميات البديلة لصور المحتوى والعناوين والمواعيد والروابط، ودمج النصوص غير التفاعلية والبطاقات أحادية الإجراء فقط (`MergeSemantics`) مع إبقاء أزرار البطاقات متعددة الإجراءات منفصلة التركيز (`test/perf_semantics_trim_test.dart`).
  - رصد أي فشل في تحميل الحزم المؤجلة عبر `ErrorReporting.capture(..., section: 'deferred_chunk')`، مع ربط مهلة إعادة التحميل التلقائي (**4 ثوانٍ**) بمعرّف الحزمة النشطة وإعادة تحميل الصفحة عند «إعادة المحاولة» لأخطاء عدم تطابق الحزمة (`ADR-103`).
  - الاحتفاظ الكامل بخطوط OpenType العربية دون تجزئة (`pyftsubset`) لحماية تشكيل النصوص وعلامات التشكيل في قراءات القطمارس والخط العربي (`GSUB`/`GPOS`)، مع بقاء حزم أندرويد المقتطعة (~15 ميجابايت) داخل الحدود القصوى.
- **بديل `Intl.v8BreakIterator`**: محرك Flutter يستخدم هذه الواجهة القديمة في Chrome لتقسيم السطور، فيعتبرها Lighthouse
  «واجهة مهملة». سكربت صغير قبل `flutter_bootstrap.js` يستبدلها بأخرى مبنية على `Intl.Segmenter` القياسية (اختُبرت
  على 2157 نصًا من الموقع: 3 فروق فقط في نصوص Markdown/أكواد). يُحذف عندما يتوقف Flutter عن استخدامها.
- **الاستضافة** (`firebase.json`): إعادة التوجيه إلى `index.html` للمسارات التي **بلا امتداد** فقط (`^/[^.]*$`)، فروابط
  الصفحات (`/admin`، `/section/...`، `/page/...`، صفحات التفاصيل) تعمل، أما الملفات غير الموجودة (`/.well-known/ard.json`،
  `*.map`) فترجع 404 حقيقيًا. وقاعدة ثانية تغطي `/section/...` و `/page/...` وصفحات التفاصيل حتى لو كان المعرّف يحتوي نقطة. أُضيفت ترويسة `Cross-Origin-Opener-Policy:
  same-origin-allow-popups`.
- بناء الويب في `ci.yml` و `deploy.yml` يضيف `--source-maps` (خرائط المصدر لأخطاء أوضح في Sentry و Lighthouse).
- **تحسين مسار الإقلاع الحرج والكاش (`ADR-122` / P1)**:
  - لا ينتظر `ErrorReporting.run` تهيئة Sentry قبل تشغيل الواجهة؛ تبدأ `runApp` فورًا وتُؤجَّل `SentryFlutter.init` لما بعد أول إطار (+500 مللي ثانية) مع حفظ حتى 16 خطأ مبكرًا لإرسالها لاحقًا واحترام مفتاح إيقاف التقارير في `/admin`.
  - تُعطى إشارات التحميل المسبق لحزم Firebase (`firebase-app.js` و`firebase-firestore-pipelines.js`) في `web/index.html` أولوية منخفضة (`fetchpriority="low"`)، ويضيف سكربت `tool/fingerprint_web_bundle.py` وسم `<link rel="preload" href="main.<hash>.dart.js" as="script" fetchpriority="high">` داخل `index.html` وصفحات المسارات الثابتة تلقائيًا.
  - استبدال `no-cache, no-store, must-revalidate` في `firebase.json` للمسارات و`**/*.html` و`flutter_bootstrap.js` بـ `no-cache, max-age=0, must-revalidate` بما يسمح لـ `bfcache` باستعادة الصفحة عند الرجوع دون إرسال طلب أو إعادة فحص HTML، مع التحقق من الخادم عند كل طلب أو تحميل عادي.
- **أدوات قياس الأداء وخط الأساس (ADR-121 / P0)**:
  - يُسجِّل `web/index.html` علامتَي توقيت للمتصفح (`performance.mark`): `flutter-first-frame` عند أول إطار و`app-content-ready` عند جاهزية المحتوى الحقيقي عبر `ContentReady.signal()`.
  - سكربت `tool/perf/run_lighthouse.mjs` ينفّذ 3 فحوصات موبايل و3 ديسكتوب على `/`, `/mass-schedule`, `/about` ويطبع جدول الوسطاء متضمنًا `lcpElement` (`LCP Element`) و`duplicateTransfers` (`Dupes`) و`scriptEvalMs` (`Script Eval`) و`consoleErrors` (`Console Err`) ويحفظ النتائج الخام في `.work/perf/` (مع خيارَي تعطيل عزل المواقع `site-isolation` لتفادي خطأ `NO_NAVSTART` في Chrome/Edge الحديث مع إطار تسجيل Firebase).
  - تحقّق محليّ لـ `ADR-128` على `/` ببناء `--release`: حقق Lighthouse لسطح المكتب `LCP = 0.24s` (`<= 1.0s`) مع `A11y = 100` و`SEO = 100`، وأكدت فحوصات CDP وجود `0` عناصر `hk-tile` و`0` عناصر `<video>` ملحقة بالـ DOM، وظهور `div#splash > h1` فقط في قياسات LCP. (التحقق الحي بعد الدمج والنشر معلق حتى دمج التغييرات وإتمام Step B).
  - سكربت `tool/perf/top_libs.py` يقرأ مخرجات `flutter build web --release --dump-info` (`build/web/main.dart.js.info.json`) لترتيب أكبر 25 حزمة ومكتبة داخل الحزمة المبنية.
  - جدول خط الأساس الحي قبل التعديلات موثّق بالكامل في `docs/perf/README.md` (درجة الأداء `60`، وقت الحظر الكلي على الهاتف `45–50 ثانية`، فشل `bfcache` على جميع المسارات).
- الاختبارات: `test/pagespeed_test.dart` و `test/content_ready_test.dart` و `tool/perf/run_lighthouse.test.mjs` و `tool/perf/top_libs_test.py`.

## النتائج

| | الأداء | سهولة الوصول | أفضل الممارسات | SEO | التصفح الآلي |
|---|---|---|---|---|---|
| قبل — هاتف (PSI، 4 نوفمبر) | 56 | 100 | 77 | 100 | 2/4 |
| قبل — كمبيوتر | 60 | 100 | 77 | 100 | 2/4 |

نتائج ما بعد النشر مسجّلة في وصف PR #29.

## الحدود والمشاكل المعروفة

- الموقع تطبيق Flutter (CanvasKit): يجب تحميل `main.dart.js` (حوالي 3 ميجابايت) ومحرك CanvasKit وتشغيلهما قبل ظهور
  الصفحة الحقيقية، لذلك يبقى «إجمالي وقت الحظر» و«مؤشر السرعة» أعلى من حدود اللون الأخضر خاصة على الهاتف. الوصول إلى
  90+ يحتاج صفحات HTML مُعدّة مسبقًا للصفحات العامة — خارج نطاق هذا التغيير.
- نُفّذ في PR #30: إبقاء شاشة البداية حتى تصل البيانات، وتأخير الفيديو والحركة حتى يهدأ المتصفح. المتبقي: صفحات HTML مُعدّة مسبقًا.
