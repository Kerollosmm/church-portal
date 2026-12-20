# البنية العامة للتطبيق

هذا الملف يشرح كيف يتركّب التطبيق من الداخل: هيكل كود Flutter، التوجيه بين الصفحات، Firebase وقاعدة البيانات
وقواعد الأمان، طريقة تحميل البيانات (الذاكرة المؤقتة أولًا)، النسخة المدمجة الاحتياطية، الاستضافة، ومسارات
CI/CD. التفاصيل الأعمق بالإنجليزية في [`docs/memory-bank/03-architecture.md`](../docs/memory-bank/03-architecture.md)
و [`04-data-model.md`](../docs/memory-bank/04-data-model.md) و [`05-firebase.md`](../docs/memory-bank/05-firebase.md).

## 1. الصورة الكبيرة

```
الزائر (متصفح أو تطبيق Android)
        │
        ▼
 Firebase Hosting (الموقع maximos-domadios-church)  ──►  ملفات Flutter web المبنية (build/web)
 Cloudflare Pages (`maximos-domadios-church.pages.dev`، مرحلة 1 بالتوازي — `ADR-234`)
        │
        ├── Cloud Firestore  ← كل المحتوى والإعدادات ورسائل التواصل
        ├── Firebase Auth    ← دخول المشرفين فقط (بريد + كلمة مرور)
        ├── App Check        ← reCAPTCHA Enterprise على الويب / Play Integrity على Android
        ├── Firebase AI Logic (Gemini) ← المساعد الذكي «اسأل الكنيسة»
        ├── Sentry (خدمة خارجية) ← تقارير الأعطال التقنية فقط، بدون بيانات شخصية
        └── Cloudflare Web Analytics (اختياري، بدون cookies) ← إحصاء الزيارات العامة على الإنتاج فقط (`ADR-130`)
```

- **الخطة: Spark (مجانية)**. لذلك: لا Cloud Functions، والصور المرفوعة تُخزَّن داخل Firestore نفسها
  (مجموعة `media`) بدل Cloud Storage. انظر [features/images-and-media.md](features/images-and-media.md).
- قاعدة البيانات Firestore في `europe-west1`.

## 2. هيكل كود Flutter (`lib/`)

| المجلد | المحتوى |
|---|---|
| `lib/main.dart` | نقطة البداية: `ErrorReporting.run(_start)` (Sentry)، تحميل النسخة المدمجة `SeedData.load()` وتشغيل Firebase معًا، ثم اختيار مصدر البيانات |
| `lib/app.dart`, `lib/router.dart` | التطبيق، الثيم، والتوجيه (`go_router`) |
| `lib/config/app_config.dart` | ثوابت البناء: نموذج Gemini الافتراضي، مفتاح reCAPTCHA، DSN الخاص بـ Sentry، مسار `/admin` |
| `lib/core/` | الترجمة `l10n.dart`، الثيم `theme.dart` (تصفير `letterSpacing` لكل أنماط النص في العربية عبر `localeNeedsZeroLetterSpacing` وفق `ADR-155` مع الإبقاء على تباعد Material 3 في الإنجليزية وأرقام الهواتف `LTR`)، حفظ اللغة، وسم `<html lang>` والـ canonical، بيئة الحركة |
| `lib/domain/` | **منطق العمل بلغة Dart خالصة** مع اختبارات: الجداول وتوقيت القاهرة (`CairoTime`)، `features.dart`، الثيمات، آية اليوم، المساعد، الخصوصية في تقارير الأخطاء… |
| `lib/data/` | الاتصال بـ Firebase: `content_repository.dart` (القراءة العامة)، `admin_repository.dart` (كتابة المشرفين)، `firebase_bootstrap.dart` و`auth_loader.dart` (تهيئة Firebase وتأجيل سكربت `firebase-auth.js` على الويب)، `media_repository.dart`، `error_reporting.dart`، `app_check_providers.dart` |
| `lib/state/providers.dart` | مزودات Riverpod 3 التي تربط البيانات بالواجهة |
| `lib/ui/pages/` | الصفحات العامة |
| `lib/ui/admin/` | لوحة التحكم (`admin_page.dart`, `admin_schema.dart`, `features_editor.dart`, `admin_validators.dart` ومجلد `validators/`…) |
| `lib/ui/widgets/` | العناصر المشتركة: الهيكل والقائمة والتذييل `app_shell.dart` و `common.dart`، الواجهة والفيديو، الخريطة، الصور |

قواعد مهمة للمطورين (من `AGENTS.md`): أي تغيير في حقل يلمس **أربعة أماكن معًا**: النموذج في `lib/domain/`،
مخطط لوحة التحكم `lib/ui/admin/admin_schema.dart`، `firestore.rules`، ومولّد البذور `tool/gen_seed.py` (+ الاختبارات).
كل منطق الوقت يمر عبر `CairoTime` (توقيت Africa/Cairo)، والأيام بترقيم ISO من 1 إلى 7، والأوقات بصيغة `"HH:mm"`.

## 3. التوجيه (الصفحات والروابط)

التوجيه في `lib/router.dart` بروابط نظيفة بدون `#` (`usePathUrlStrategy`)، والاستضافة تعيد أي رابط إلى `index.html`.

| الرابط | الصفحة | القسم الذي يتحكم فيه |
|---|---|---|
| `/` | الرئيسية | لا يُغلق أبدًا |
| `/about` | عن الكنيسة | `history` أو `saints` أو `priests` أو `departedPriests` (يكفي واحد مفعّل) |
| `/mass-schedule` | مواعيد القداسات | `schedule` |
| `/church-education` | التربية الكنسية والاجتماعات | `meetings` |
| `/church-activities` | الأنشطة والكورالات | `activities` |
| `/public-services` | الخدمات العامة | `services` |
| `/contact` | تواصل معنا | `contactInfo` أو `socials` أو `contactForm` |
| `/section/<slug>` | قسم مخصص | `customSections` + `visible` للقسم |
| `/page/<slug>` | صفحة مخصصة | `customPages` + `visible` للصفحة |
| `/church-education/<id>` وغيرها | صفحة تفاصيل عنصر | نفس قسم الصفحة الأم |
| `/ask` | المساعد الذكي (يُحمَّل كجزء منفصل فقط عند تفعيله) | `assistant` |
| `/search` | البحث العام في محتوى الموقع (جزء منفصل، لا يظهر في محركات البحث) | أي قسم قابل للبحث (`schedule`، `meetings`، `activities`، `services`، `priests`، `departedPriests`، `saints`، `milestones`، `alerts`، `customSections`، `customPages`) — لا يشترك في مزوّدات الأقسام الموقوفة |
| `/admin` | لوحة التحكم (جزء منفصل، لا يظهر في محركات البحث) | — |

- كل صفحة عامة ملفوفة بـ `FeatureGate`: إذا كان قسمها موقوفًا تظهر رسالة «هذا القسم غير متاح حاليًا».
- **البحث التدرّجي في `/search` (`lib/domain/site_search.dart`، `lib/ui/pages/search_page.dart`، `lib/ui/widgets/highlight_target.dart`):** يبحث محليًا في المجموعات العامة و`settings/church` (العنوان، الهواتف، المواصلات، التاريخ، الأسقف، المذابح) دون قراءات Firestore إضافية، ويحدّث الرابط موضعيًا عبر `Router.neglect` + `context.replace` مع الحفاظ على `?lang=en` دون تكديس سجل المتصفح، مع ظهور فوري لزر المسح (`×`) وعرض إجمالي النتائج وعدد كل مجموعة ومقتطف سطر واحد عند تطابق الحقول التفصيلية. تربط نتائج القداسات مباشرةً بـ `/mass-schedule?tab=...&highlight=...` أو `?season=...&highlight=...`، وتربط العناصر غير التفصيلية وبيانات الكنيسة بـ `?highlight=...` لتمرير الهدف وإبرازه مؤقتًا، بينما يحفظ `AppShell` (`resolveBackTarget`) مسار `/search?q=...` عند الرجوع من صفحات النتائج. يعرض نصًا إرشاديًا مبسّطًا قبل الكتابة، ثم يعرض هيكل التحميل `SkeletonList` أثناء انتظار المجموعات المفعّلة بدل إظهار «لا توجد نتائج» مبكرًا، ويُظهر النتائج فور وصول أي مجموعة مطابقة مع تنبيه خفيف لبقية الأقسام التي ما زالت تُحمَّل أو شريط «إعادة المحاولة» عند تعذّر تحميل بعض الأقسام، ويعرض `ErrorState` إذا تعذّر التحميل دون نتائج. زر «إعادة المحاولة» يعيد طلب المجموعات الفاشلة فقط (`rawCategoriesProvider` و`rawPagesProvider` و`settingsProvider` وبقية مزوّدات التدفق المتعثرة) دون التأثير على الأقسام السليمة، ولا يرسل نص البحث في أي تقارير أخطاء.
- رابط غير موجود يعرض صفحة «غير موجودة» مع زر العودة للرئيسية (`noindex`).
- تحويل الروابط الشائعة (Redirects): يتم تحويل المسارات `/activities` → `/church-activities`، و`/priests` → `/about`، و`/notices` → `/notifications`، و`/donations` → `/page/donations` تلقائيًا مع الاحتفاظ بالمعاملات (`query parameters`).
- اللغة في الرابط: الإنجليزية تضيف `?lang=en`، والعربية بدون أي معامل (الرابط الأساسي). انظر
  [features/localization.md](features/localization.md).
- `/admin` و `/ask` وجميع الصفحات الفرعية العامة على الويب (`router_pages_web.dart`: `/about`، `/mass-schedule`، `/church-education`، `/church-activities`، `/public-services`، `/contact`، `/search`، `/notifications`، `/readings/:date`، `/section/:slug`، `/page/:slug`، وصفحات التفاصيل) «مؤجلة» (deferred): ملفات JavaScript منفصلة لا يحمّلها الزائر عند فتح الصفحة الرئيسية `/` (`ADR-123`)، بينما تعمل مباشرة على التطبيق والاختبارات (`router_pages_stub.dart`).
- **التحميل الكسول لـ Firebase Auth وApp Check على الويب (`ADR-125`، `ADR-237`):** يضبط `web/boot_splash.js` المتغير `window.flutterfire_ignore_scripts = ['messaging', 'auth', 'app_check']` حتى لا يطلب المتصفح `firebase-auth.js` أو `firebase-app-check.js` أثناء تشغيل `bootstrapFirebase()` على الصفحات العامة، مع حارس `isDeferredAuthInitFailure(...)` في `lib/data/firebase_bootstrap.dart` لإبقاء Firestore يعمل بصورة طبيعية عند نجاح `[DEFAULT]`. وعند فتح `/admin` فقط، ينتظر `adminAuthLoadedProvider` (`autoDispose`) دالة `ensureFirebaseAuthLoaded()` (`lib/data/auth_loader*.dart` عبر `importModule` ومهلة 10 ثوانٍ وإلحاق `?retry=N` عند إعادة المحاولة) لتحميل `firebase-auth.js` مرة واحدة قبل إنشاء `FirebaseAuth.instance`، مع عرض `ErrorState` وزر «إعادة المحاولة» عند تعذّر التحميل. وعند فتح `/ask` فقط، يستدعي `lib/data/app_check_providers.dart` دالة `ensureFirebaseAppCheckLoaded()` (`lib/data/app_check_loader{,_stub,_web}.dart`) قبل `FirebaseAppCheck.instance.activate(...)` مع إبقائها داخل الجزء المؤجل لـ `/ask`.
- **تحسينات WebAssembly / Skwasm والإقلاع البارد والرسم على الويب (`ADR-237`):** يُبنى تطبيق الويب بـ `--wasm --no-web-resources-cdn --source-maps` لتشغيل Skwasm متعدد الخيوط تلقائيًا على المتصفحات الداعمة (مع التراجع التلقائي إلى `main.*.dart.js` و150 جزء `.part.js` للمتصفحات الأخرى)، وتستخدم `web/boot_preload.js` بيانات `<meta name="app-boot-assets">` لتحميل ملفات المحرك الفعلي فقط بالتوازي مع الجلب المفرد لخطّي `Lalezar-Regular.ttf` و`IBMPlexSansArabic-Regular.ttf` في `web/boot_font.js`. أُضيف `PrewarmedStream` و`FirestoreRepository.prewarmBootstrap()` لبدء اشتراكي `settings/church` و`settings/features` قبل `runApp` دون قراءات مكررة، وقُسّم طابور `ContentReady` إلى ثلاث أولويات (`IdlePriority`: `interactive` ثم `ambient` ثم `background`) مع إفساح المجال للمتصفح بين كل مهمة، وأُزيلت طبقات `saveLayer` المكلفة عبر `foldBottomFeatherIntoGradient` واستبدال `ShaderMask` في التذييل بتدرّج `DecoratedBox` (`footerTopFade`) وإزالة `RepaintBoundary` حول `ShaderMask` في `HeroStage` و`_PaintedPatron` لمنع انزياح الطبقات أثناء التمرير على Skwasm، واستبدال `AnimatedOpacity` بـ `Image.opacity` و`FadeTransition`، مع تحسين واجهة الخريطة الكسولة (`mapFacadeIcon` فوق الزر دون تداخل). وتبقى شاشة `#splash` خفيفة ومحايدة للألوان الموسمية بتلاشٍ سريع (`200ms` / إزالة بعد `220ms`) وتنتظر اكتمال رسم الإطار الأول قبل الإخفاء.
- **منع طلبات الخطوط الخارجية وتكرار تنزيل `.ttf` وتأجيل `daily_verses.json` على الويب (`ADR-126`، `ADR-128`):** يضبط `lib/core/theme.dart` المتغير `AppFonts.body = 'Roboto'` ويعرّف `pubspec.yaml` العائلة `Roboto` وحدها لملفات `IBMPlexSansArabic` المدمجة (دون تكرار عائلة `Plex`) مع تحديد `fontFamily: AppFonts.body` في `ActionChipButton` (`lib/ui/widgets/cards.dart`)، فلا يطلب CanvasKit خطوط `Roboto` أو `NotoSansArabic` من `fonts.gstatic.com` ولا يُنزّل ملفات `.ttf` نفسها مرتين بالتوازي، بينما تبقى ملفات `.ttf` كاملة لحفظ التشكيل والربط العربي وتتحقق `verifyFontManifest` (`tool/check_web_bundle.mjs`) من غياب `duplicateAssets` عبر العائلات. وفي `web/index.html` يُجلب `Lalezar-Regular.ttf` مرة واحدة عبر `FontFace` (لعنوان `#splash h1`) مع تسليم الـ `ArrayBuffer` لمرة واحدة إلى `window.fetch` الخاص بـ CanvasKit بدلًا من `<link rel="preload" as="font">` و`@font-face`. كما ينتظر `dailyVersesProvider` (`lib/state/providers.dart`) بوابة `dailyVersesIdleGateProvider` (`ContentReady.whenIdle` على الويب فقط عبر `kIsWeb`، بحد أقصى `ContentReady.maxWait` = 9 ثوانٍ موازٍ لمهلة `#splash` من أول وصول للبوابة حيث يُطلِق `ContentReady.signal()` ثم ينتظر خمول المتصفح إذا لم تصل إشارة الجاهزية قبلها) ليُحمَّل ملف `assets/verses/daily_verses.json` (`162.6 KB`) بعد `app-content-ready` في الحالة المعتادة، بينما يحتفظ `HeroVerse` بمساحة `HeroVerse._loadingSlot` (`Key('heroVerseLoading')`) أثناء الانتظار وتعرض `ReadingsPage` الآية الثابتة فورًا أو مؤشر تحميل (`CircularProgressIndicator`) أثناء انتظار `seasonsProvider` أو `dailyVersesProvider`.
- **منع اختطاف LCP على سطح المكتب (`ADR-128`):** ترسم `HeroAmbientLayer` (`lib/ui/widgets/hero_ambient_web.dart`) شريط السحب الثلاثي (`clouds.webp`) على لوحة `<canvas class="hk-haze">` بدل عناصر `<div class="hk-tile">` بـ CSS `background-image`، وتعرض `HeroVideo` (`lib/ui/widgets/hero_video_web.dart`) إطارات الفيديو (`hero_clouds.mp4`) على `<canvas class="hk-video">` من عنصر `<video>` خارج شجرة الـ DOM (~30 إطار/ثانية)، حتى لا يسجّل المتصفح عناصر متأخرة كمرشح LCP بعد اختفاء `#splash`.
- **تخفيف شجرة الدلالات أثناء التمرير مع بقاء `ensureWebSemantics()` مفعّلة (`ADR-127`، `ADR-227`):** تبقى دلالات الويب مفعّلة دائمًا لقارئات الشاشة ومحركات البحث، بينما تُستبعد العناصر الزخرفية والصور البديلة الفارغة والأيقونات التزيينية وخط الزمن والفواصل وصناديق التحميل بـ `ExcludeSemantics`، وتحتفظ صور المحتوى في `MediaImageView` بتسميتها البديلة (`Semantics(container: true, image: true, excludeSemantics: true)`) دون عقد فرعية فارغة، وتُدمج بـ `MergeSemantics` بطاقة `DirectoryCard` أحادية الإجراء أو الكتل النصية غير التفاعلية فقط (`NextMassCard`, `PhoneRow`, `_PatronsTeaser`, `CustomPageCard`, `Footer`) مع الإبقاء على كل زر أو رابط في البطاقات متعددة الإجراءات قابلًا للتركيز منفردًا. ولحماية التمرير على الويب عند ظهور/اختفاء الطبقات الجذرية (`Tooltip` و`AlertDialog` و`SnackBar`) ومنع إعادة ضبط `scrollTop` إلى `0` في شجرة `flt-semantics` (`flutter/flutter#197428`)، يفعّل `ensureWebSemantics()` حارس `installWebSemanticsScrollGuard()` (`lib/core/semantics_scroll_guard*.dart`) الذي يتتبع مواضع التمرير ويعيدها فوريًا عند إعادة إدراج العقد في DOM.
- **تأجيل مؤقتات التحريك المستمرة على الويب لما بعد شاشة البداية (`ADR-129`):** أُضيفت `ContentReady.whenSignalled` و`ContentReadyWaiter` (`lib/core/content_ready.dart`) بحيث تبقى `SkeletonBox` و`BootSafeSpinner` (داخل `FeatureGate` و`DeferredLoader`) ثابتةً على الويب أثناء تغطية `#splash` للشاشة حتى تنطلق `ContentReady.whenSignalled`، كما يبقى كل من `HeroStage` (`_clock`) و`_PulseDot` ثابتًا على الويب حتى تكتمل `ContentReady.whenIdle` (دون تغيير سلوك تطبيق الهاتف والاختبارات خارج الويب)؛ لمنع رسم مئات الإطارات المخفية خلف شاشة البداية وإتاحة بدء اتصالات Firestore مبكرًا.
- **تأجيل توطين التواريخ (`intl`) واستبعاد مفوّض `CupertinoLocalizations` من حزمة الويب الرئيسية (`ADR-231`):** يعتمد `MaterialApp.router` في `lib/app.dart` على `AppMaterialLocalizationsDelegate` الخفيف الخالي من `package:intl` (`ArabicMaterialLocalizations` في `lib/core/date_localizations.dart`) مع عزل `AppCupertinoLocalizationsDelegate` للأنظمة الأصلية والاختبارات فقط (`date_localizations_cupertino_io.dart` مقابل `date_localizations_cupertino_web.dart` على الويب)، بينما يفعّل `DeferredDateLocalizationsScope` (`lib/ui/widgets/deferred_date_localizations.dart`) مفوّض `ArabicFlexibleDateLocalizationsDelegate` ورموز `lib/core/app_date_symbols.dart` داخل المسارات المؤجلة التي تستدعي `showDatePicker` فقط (`/contact` و`/admin` و`pushAdminRoute` و`showScheduleDatePreview`)، مما يزيل `package:intl` بالكامل من `main.dart.js`.

## 4. Firestore: المجموعات والحقول الرئيسية

| المجموعة / المستند | المحتوى | القراءة | الكتابة |
|---|---|---|---|
| `liturgies` | القداسات والعشيات والتسابيح | عامة | مشرف |
| `seasons` | المواسم (أسبوع الآلام، القيامة، الميلاد، النهضات…) | عامة | مشرف |
| `meetings` | الاجتماعات ومدارس الأحد | عامة | مشرف |
| `facilities` | الخدمات العامة | عامة | مشرف |
| `activities` | الأنشطة والكورالات | عامة | مشرف |
| `priests` | الآباء الكهنة (`status`: `serving` / `departed`) | عامة | مشرف |
| `saints` | الشفعاء | عامة | مشرف |
| `milestones` | محطات «قصتنا» | عامة | مشرف |
| `alerts` | التنويهات العاجلة | عامة | مشرف |
| `categories`, `entries`, `pages` | الأقسام المخصصة وعناصرها والصفحات المخصصة | عامة | مشرف |
| `settings/church` | بيانات الكنيسة (الاسم، العنوان، الهواتف، التواصل الاجتماعي، التاريخ، المذابح، `assistantEnabled`) — وهو أيضًا **علامة أن القاعدة مُعبّأة** | عامة | مشرف |
| `settings/features` | مفاتيح الأقسام وترتيب الرئيسية والواجهة والثيمات وآية اليوم والتذييل و`errorReporting` | عامة | مشرف |
| `settings/contact` | أنواع رسائل التواصل | عامة | مشرف |
| `settings/assistant` | إعدادات المساعد الذكي | عامة | مشرف |
| `media/{id}` | الصور المرفوعة (بايتات مضمّنة) | قراءة مستند واحد عامة، القائمة للمشرف | مشرف |
| `contact_messages` | رسائل الزوار | **مشرف فقط** | الزائر ينشئ فقط (بشروط)، المشرف يعدّل الحالة والملاحظات وحقل `deletedAt` للتراجع ويحذف |
| `meta/contact_rate` | عدّاد منع الإغراق لنموذج التواصل | لا أحد | مع كل رسالة فقط |
| `admins/{uid}` | المشرفون `{email, role}` | صاحب الحساب نفسه أو المالك | المالك فقط (ولا يغيّر نفسه) |
| `admin_revisions/{revId}` | لقطة آخر حفظ واحدة لكل مستند (`{col}__{docId}` — ADR-096) | **مشرف فقط** | مشرف (وتتطلب المسارات والمفاتيح المحمية وعلامة `ownerOnly` دور المالك) |

حقول مشتركة في معظم العناصر: `visible` (إخفاء دون حذف)، `order` (الترتيب)، `sample` (بيانات غير مؤكدة؛ تظهر
في لوحة التحكم فقط منذ PR #39، ولا علامة لها في الموقع العام)، وحقول ثنائية اللغة بنمط `nameAr` / `nameEn`.

## 5. قواعد الأمان (`firestore.rules`)

- `isAdmin()` = مستخدم مسجّل وله مستند في `admins/{uid}`؛ `isOwner()` = نفس الشيء و `role == 'owner'`.
- كل كتابة من المشرف **مُتحقَّق منها** بدوال `validContent` و `validChurch` و `validFeatures` و
  `validContactSettings` و `validAssistant`: قائمة مفاتيح مسموح بها، أنواع، وأطوال قصوى. حقل جديد لا يُضاف للقواعد =
  الحفظ يفشل بـ `permission-denied`.
- الزائر لا يستطيع قراءة الرسائل أبدًا، ويستطيع إنشاء رسالة فقط مع تحديث `meta/contact_rate` في نفس الدفعة،
  ولا يتقدم هذا العدّاد إلا مرة كل **10 ثوانٍ** على مستوى الموقع كله.
- مستندات `settings` لا تُحذف أبدًا.
- اختبارات القواعد في المحاكي: `tool/rules_test/rules.test.mjs` (تعمل في CI).

## 6. طريقة تحميل البيانات: الذاكرة المؤقتة أولًا

يحتفظ Firestore بنسخة محلية (cache بحجم 40 م.ب على الويب مع تفعيل المزامنة متعددة التبويبات `WebPersistentMultipleTabManager` وفق ADR-078 حتى لا تتصادم التبويبات المفتوحة لنفس الموقع على قفل IndexedDB، وبحجم 100 م.ب على أندرويد والمنصات الأصلية وفق PR 6F-1 / ADR-091). عند فتح الصفحة يرد أولًا من النسخة المحلية ثم من الخادم بعد
لحظات. التطبيق يتعامل مع هذا هكذا (`lib/data/content_repository.dart`):

- **الأقسام الأساسية** (القداسات، المواسم، التنبيهات، الاجتماعات، الأنشطة، المرافق، الآباء، المحطات، القديسون): تعرض القراءة المخزّنة غير الفارغة فورًا (`0 ms`) ثم تتحدث تلقائيًا عند وصول الخادم، أما عند خلو الكاش فتُدار عبر `guardTimeSensitive` كما في البند التالي.
- **المحتوى المخصص** (`categories` و `entries` و `pages`): ليس له نسخة مدمجة، لذلك يستخدم `settleFirst`
  (PR #23، محدث في PR 6F-1 وPR 6F-2): ينتظر حتى **8 ثوانٍ** عند خلو الذاكرة المحلية لتفادي عرض «هذه الصفحة غير متاحة حاليًا» خطأً (حتى لو كان الجهاز بلا إنترنت)، أما إذا وُجدت بيانات مخبأة غير فارغة فيستقر خلال **1.5 ثانية** عند الاتصال أو **فوراً (0 مللي ثانية)** عند انقطاع الاتصال المرتبط بـ `ConnectivityEnv` في `lib/main.dart` ثم يعرض آخر قراءة محفوظة مع إبقاء الهياكل محكومةً بمهلة واضحة. كما يعرض `OfflineBanner` (`lib/ui/widgets/offline_banner.dart`) تنبيهاً لطيفاً أعلى الصفحات ولوحة التحكم عندما تشير إشارات المتصفح أو الجهاز (`connectivity_plus` المعزولة في `connectivity_env_io.dart` خارج حزمة الويب الرئيسية) إلى عدم وجود اتصال، مع `excludeSemantics: true` حتى يقرأه قارئ الشاشة مرةً واحدة فقط.
- **مستندات الإعدادات** (`settings/features` و `settings/contact` و `settings/assistant`): المستند المخزَّن «يثبت
  نفسه» ويحلّ محل القيم الافتراضية في الكود حتى لو لم يُجب فحص التعبئة (PR #23).
- **الحارس الزمني للتدفقات (`lib/data/stream_watchdog.dart`، ADR-089، ADR-091، ADR-103):** يغلف المجموعات المزروعة التسع (`liturgies` و `seasons` و `alerts` و `meetings` و `activities` و `facilities` و `priests` و `milestones` و `saints`) بالإضافة إلى `settings` و `features` بمهلة **8 ثوانٍ**؛ عند تأخر المستمع الحي يقرأ `Source.cache` أولًا، وتُطلق `features()` تحديثًا خلفيًا من الخادم (`refreshServer` عبر `Source.server`) خلف الكاش كي لا تبقى مفاتيح الأقسام أو فحص التحديث الإلزامي عالقة على نسخة قديمة. تعود `settings`/`features` (أو القاعدة غير المُعبّأة) إلى البذرة عند غياب الكاش، بينما تُصدر المجموعات التسع خطأ مهلة (`ErrorState` + «إعادة المحاولة»، مع تجاهل `AlertBanner` للأخطاء بصمت في الصفحة الرئيسية) بدل عرض بيانات بذرة كأنها حية، مع إبقاء الاشتراك الحي مفتوحًا للتعافي التلقائي.
- **استعادة الحزم المؤجلة على الويب (`DeferredLoader` و `deferred_action.dart`، ADR-103، ADR-157):** عند عدم تطابق حزمة مؤجلة بعد نشر نسخة جديدة (`'not loaded'`) يتحقق `reloadStaleDeferredChunk` من `navigator.onLine` ويربط علامة إعادة التحميل بمعرّف الحزمة النشطة (`main.<hash>.dart.js`) لإعادة التحميل مرة واحدة لكل إصدار وبمهلة انتظار أقصاها **4 ثوانٍ** تتحول بعدها إلى بطاقة أو إشعار «إعادة المحاولة». وعند الضغط على «إعادة المحاولة» لا يُعاد تحميل الصفحة بالكامل (`forceReloadStaleDeferredChunk`) إلا عندما يكون المتصفح متصلًا والخطأ من نوع `DeferredLoadException` (عبر `shouldForceReloadOnDeferredRetry` لتغطية عدم تطابق الحزمة أو حذف ملف `.part.js` في صفحات `bfcache`)، أما عند انقطاع الإنترنت فتُعاد محاولة `loadLibrary()` داخل التطبيق دون فقدان الصفحة المحمّلة.

## 7. النسخة المدمجة الاحتياطية (seed fallback)

- الملف `assets/seed/seed.json` مدمج داخل التطبيق ويُولَّد من `tool/gen_seed.py` (لا يُعدَّل يدويًا).
- عند التحقق من تعبئة القاعدة (`SeedGate`)، يفحص التطبيق أولًا وجود `settings/church` في الكاش المحلي (`Source.cache`)؛ إن وُجد يُنهي الفحص فورًا دون انتظار 8 ثوانٍ مع إطلاق تحديث خفي من الخادم (`Source.server`). وإن غاب أو فشل يتحقق من الخادم (مهلة 8 ثوانٍ):
  - **إن كانت القاعدة غير مُعبّأة صراحةً** (`settings/church` غير موجود على الخادم، `gate.markerAbsent == true`): يُعرض المحتوى المدمج **ويبقى الاشتراك مفتوحًا**، فإذا وصلت بيانات حقيقية بعد التعبئة تحل محله.
  - **إن لم يُجب الفحص أو تعذّر الاتصال (حالة غير مؤكدة، `markerAbsent == false`)**: تعود مستندات الإعدادات (`settings` و `features` بعد فحص `Source.cache` أولًا، وكذلك `contactSettings` و `assistantSettings` عبر `_guard`) إلى قيمها الافتراضية/المدمجة مع بقاء الاشتراك مفتوحًا، **أما المجموعات المزروعة التسع (`guardTimeSensitive`)** فتصدر عند خلو الكاش خطأ `TimeoutException` (`ErrorState` + «إعادة المحاولة»، مع تجاهل `AlertBanner` للأخطاء بصمت) بدل عرض محتوى مدمج كأنه حيّ، وتبقى مشتركةً للتعافي التلقائي عند عودة الشبكة.
- إن لم يكن Firebase متاحًا أصلًا (`SeedRepository`) يعمل الموقع كله على النسخة المدمجة، ونموذج التواصل لا يرسل.
- أثناء عرض أي جزء من النسخة المدمجة يظهر في التذييل: «تعرض البيانات المحفوظة مع التطبيق».
- **إثبات التعبئة مشترك بين كل البيانات (PR #30، ADR-038)**: مستمع `settings/church` المباشر، بمجرد أن يرى المستند
  موجودًا، يُعلم الفحص (`SeedGate.markSeeded`)، فيترك كل تيار ما زال على النسخة المدمجة القيمة الحقيقية التي وصلته
  (`whenSeeded`). كان سبب ظهور الرسالة على الموقع المباشر رغم عمل Firestore: فحص `settings/church` ينتهي مهلته (8
  ثوانٍ) أو يرد «client is offline» عند بداية بطيئة، والتيار الذي لا تثبت قيمته نفسها (مستند اختياري غير موجود مثل
  `settings/contact` أو مجموعة فارغة) لا يصله من Firestore إلا لقطة واحدة، فيبقى على النسخة المدمجة للأبد.

## 8. الاستضافة والتحويل من الرابط القديم (`firebase.json`)

- هدفان في Hosting:
  - `app` → موقع `maximos-domadios-church` يقدّم `build/web` مع إعادة كل الروابط إلى `index.html`.
  - `legacy-redirect` → موقع `asafra-church-portal` يحوّل أي رابط بتحويل دائم **301** إلى
    `https://maximos-domadios-church.web.app/<نفس المسار>`.
- الترويسات: تخزين دائم (`public, max-age=31536000, immutable`) للحزم المبصّمة `/main.*.dart.@(js|mjs|wasm)` ولخط الأيقونات المبصّم `/assets/fonts/MaterialIcons-Regular.*.otf` (`tool/fingerprint_web_bundle.py` و`tool/fingerprint_icon_fonts.py`، PR 6G و`ADR-237`)، و`Cache-Control: no-cache` لملفات `canvaskit/**` غير المبصّمة (بعد قاعدة `**/*.@(js|mjs|wasm)`) والأجزاء المؤجلة (`main.dart.js_*.part.js`) والنسخ غير المبصّمة، و`no-cache, max-age=0, must-revalidate` للصفحات و`flutter_bootstrap.js` و`boot_preload.js` وبقية سكربتات الإقلاع و`index.html` (مما يسمح لـ `bfcache` باستعادة الصفحة، `ADR-122`)، وتخزين **7 أيام** للصور والخطوط، مع ترويسات أمان (`Cross-Origin-Opener-Policy: same-origin` و`Cross-Origin-Embedder-Policy: credentialless` لتمكين `window.crossOriginIsolated` وتشغيل Skwasm متعدد الخيوط مع السماح للموارد الفرعية `no-cors` مثل الصور والسكربتات والفيديو دون ترويسات CORP، بينما يضبط تضمين خرائط Google في `lib/ui/widgets/map_embed_web.dart` السمة `<iframe credentialless>` بشكل منفصل، و`X-Content-Type-Options`, `Referrer-Policy`, `X-Frame-Options`, HSTS, `Permissions-Policy`, و`Content-Security-Policy` مع `object-src 'none'` و`frame-ancestors 'self'` وبدون `'unsafe-inline'` في `script-src` ومع تضمين `https://maximos-domadios-church.pages.dev` و`https://maximos-domadios-church.web.app` في `connect-src` لفك تشفير أيقونات `/art/*.webp` داخل Skwasm دون الرجوع إلى عناصر DOM `<img>`).

## 9. CI/CD (`.github/workflows/`)

| المسار | متى يعمل | ماذا يفعل |
|---|---|---|
| `ci.yml` | كل `push` إلى `main`، وكل `pull_request`، وتشغيل يدوي عبر `workflow_dispatch` (مجموعة التزامن `ci-<ref>` تلغي التشغيل السابق قيد التنفيذ إلا على `refs/heads/main`) | نسخة Flutter المثبتة `3.50.0`: فحص `dart run tool/gen_cairo_tz.dart --check` ← مطابقة إصدار `firebasejs` في `web/index.html` مع `firebase_core_web` ← `flutter analyze` ← `flutter test` ← `node --test` ← بناء الويب (بيئة Sentry `ci`) ← تبصيم الحزمة الرئيسية `tool/fingerprint_web_bundle.py` ← فحص الحزم `node tool/check_web_bundle.mjs build/web` ← تبصيم خطوط الأيقونات `tool/fingerprint_icon_fonts.py` ← توليد `build/web/_headers` وحذف الملفات غير العامة (`tool/gen_cf_headers.mjs`) ← التحقق من `seed.json` وأنه مطابق لمولّده؛ ووظيفة ثانية `firestore-rules` تشغّل اختبارات القواعد في المحاكي واختبارات تطابق ترويسات Cloudflare |
| `deploy.yml` على PR | كل PR من نفس المستودع | `build` (بنسخة `3.50.0`، اختبارات + بناء بيئة `preview` **بدون مفتاح reCAPTCHA**، لذلك المساعد مخفي في المعاينة) ← `preview`: نشر على قناة معاينة `pr-<رقم>` لمدة 7 أيام وتعليق بالرابط على الـ PR؛ و`cf-preview` ينشر معاينة Pages `pr-<رقم>` إن وُجدت أسرار Cloudflare |
| `deploy.yml` على `main` | بعد الدمج | `build` (بيئة `production` مع `RECAPTCHA_SITE_KEY`) و `rules-test` ← `deploy-rules` (قواعد وفهارس Firestore، بيئة `production`) ← `deploy-live` (Hosting للموقع والتحويل القديم، ينتظر نشر القواعد أولًا)؛ و`deploy-cloudflare` ينشر Pages `maximos-domadios-church` إن وُجدت أسرار Cloudflare (`ADR-234`) |
| `seed.yml` | يدويًا فقط (Run workflow) | يرفع `seed.json` إلى Firestore. المدخلات: `admin` (UID:email)، `admin_email`، `only` (مجموعات مفصولة بفواصل)، `fill_missing`، `force` |

- السر الوحيد المطلوب: `FIREBASE_SERVICE_ACCOUNT_ASAFRA_CHURCH_PORTAL` (مفتاح حساب خدمة JSON). متغيرات المستودع:
  `RECAPTCHA_SITE_KEY` (موجود)، و `SENTRY_DSN` اختياري (غير موجود؛ البناء يستخدم الـ DSN العام في الكود).
- **تحذير مهم:** لا تشغّل `seed.yml` بخيار `force` على الإنتاج أبدًا (يستبدل تعديلات المشرفين). وحتى بدون `force`
  البذر **يعيد إنشاء أي مستند محذوف** موجود في `seed.json`. التفاصيل في
  [operations.md](operations.md).
- الدمج إلى `main` يكون **Squash merge** بعد نجاح CI، ولا يُدفع إلى `main` مباشرة.

## 10. الاختبارات

- `flutter test` (المجلد `test/`): منطق المجال، البذور، صلاحيات القواعد من جهة الواجهة، لوحة التحكم، سهولة الوصول
  (320 بكسل × تكبير نص 200%)، الثيمات وتباين الألوان، المساعد، Sentry…
- في بيئة بها proxy: `export NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost` قبل الاختبارات.
- اختبارات القواعد: `cd tool/rules_test && npm ci && npm test` (تحتاج Java 11+).
- اختبارات التكامل لوضع عدم الاتصال (`integration_test/offline_test.dart`): تُشغَّل محليًا مع محاكي Firestore (انظر [operations.md](operations.md) و[`integration_test/README.md`](../integration_test/README.md)).
