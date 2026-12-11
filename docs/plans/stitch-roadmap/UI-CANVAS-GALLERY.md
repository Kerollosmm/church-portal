# معرض النماذج البصرية وقرارات الـ UI/UX (Stitch Canvas Gallery — 38 Insights)

> يجمع هذا الدليل **كل الـ 38 Insight النشط** التي ولّد لها Stitch نماذج بصرية على Stitch Canvas، مقسّمة حسب المرحلة المستهدفة، مع **قرارنا المستقل** لكل واحد (حيث نختار أحياناً `R2` أو نرفض الاقتراح بدلاً من اتباع ترشيح Stitch الأعمى لـ `R1`).

---

## 1. Phase 11 — الأعطال الحرجة والتباين والتذكيرات

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `7935f75c-7c0a-4dba-8808-c63dadea3033` | Admin AppBar actions fail contrast across themes (`P1`) | [R1 Canvas](https://stitch.google.com/projects/5666297120158196176?node-id=38e9946d96a34d37a6f7e668807d95bb) · [R2 Canvas](https://stitch.google.com/projects/5666297120158196176?node-id=53573cc7f8d54928bf716ad3ede024dd) | **R1:** يحافظ على خلفية الشريط الشفافة ويمرر `pal.primary` و`pal.ink` · **R2:** يغير شريط الأدمن بالكامل إلى لون صلب `pal.bar` | **نختار `R1`:** يحافظ على هوية Golden Hour ولا يكسر شكل الأدمن الحالي |
| `0d151274-d1cf-43a0-93e5-b8a8a1b1e3b1` | Holy Week dark theme breaks admin control contrast (`P1`) | [R1 Canvas](https://stitch.google.com/projects/12566944978289676219?node-id=4cad8083b87a495c86b27922dcce382a) · [R2 Canvas](https://stitch.google.com/projects/12566944978289676219?node-id=49bbafabba684817a0da563c34e8cb2d) | **R1:** يضيف `onAlert` في `SceneAccents` و`OccasionColors` ويوحّد `readableOn` · **R2:** ترقيع موضعي في 5 ملفات | **نختار `R1`:** يمنع تكرار أخطاء التباين في أي شاشة مستقبلية |
| `b63c9a2d-42b0-4901-8914-6e7a83815942` | Reminder setup shows active state without permission (`P1`) | [R1 Canvas](https://stitch.google.com/projects/14764097273897559868?node-id=17259b8558d74cb2b9e78305498dad17) · [R2 Canvas](https://stitch.google.com/projects/14764097273897559868?node-id=6cca5b80a49944fd966c103b2b712125) | **R1:** بوابة صلاحية بضغطة واحدة وحالة صادقة «محفوظ — الإشعارات متوقفة» · **R2:** محدد توصيل مع تصدير `.ics` | **نختار `R1`:** أبسط لـ 320px RTL، والـ `.ics` موجود بالفعل في البطاقة |
| `f3274eb1-1322-4bed-a6a7-92db87d5530f` | Notifications page overloads blocked states and diagnostics (`P2`) | [R1 Canvas](https://stitch.google.com/projects/5790941145819810104?node-id=b41da335cb3c4ae8ae3d0ff82dc0986b) · [R2 Canvas](https://stitch.google.com/projects/5790941145819810104?node-id=5357cfdef9a34aeeaedddffb77c8b8e5) | **R1:** دمج البطاقات المكررة في بطاقة حالة ذكية + تعطيل المفاتيح عند الحظر + تحديث حي لأندرويد · **R2:** تقسيم لتبويبين | **نختار `R1`:** يقلل التعقيد البصري دون إضافة تبويبات غير ضرورية |
| `d1448f26-976e-437c-b373-86d0d1887b5c` | Staged live clearing corrupts Today edits (`P1`) | [R1 Canvas](https://stitch.google.com/projects/2001901771449505778?node-id=0f4332df2d874e908eb8d5ab538d841d) · [R2 Canvas](https://stitch.google.com/projects/2001901771449505778?node-id=c82f2704491f4ababbc9f770b9208dbd) | **R1:** تمرير المسح عبر `DocEditor` قبل echo detection مع بانر واضح · **R2:** إزالة المسح التلقائي واستبداله بزر مسح يدوي | **نختار `R1`:** يحافظ على الحفظ في خطوة واحدة للخادم دون مفاجآت |

---

## 2. Phase 13 — تجربة الزائر العام (القراءات، الجداول، الرئيسية، الحجز)

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `83823af2-3dcb-4bd0-83a1-62bcc73be814` | Readings header overlaps seal and lacks sync (`P2`) | [R1 Canvas](https://stitch.google.com/projects/1169394937752740915?node-id=173a211030d6457bafc28d5bcae09920) · [R2 Canvas](https://stitch.google.com/projects/1169394937752740915?node-id=f9bbc77be832458bb78c8db794e6d06c) | **R1:** مسافة أمان 20px تحت الختم + تصحيح أسهم RTL + شريط قفز متزامن مع التمرير · **R2:** شريط عائم سفلي | **نختار `R1`:** يحل التداخل وتزامن الشريط بأقل تغيير في هيكل الصفحة |
| `666b5296-a39f-4870-a06f-042a0d7d756f` | Hero verse and schedule shift after load (`P2`) | [R1 Canvas](https://stitch.google.com/projects/13722953458104721591?node-id=20afaa4bf41548928d58ee0b0df4deb6) · [R2 Canvas](https://stitch.google.com/projects/13722953458104721591?node-id=835a977baa014223a797173a199794ab) | **R1:** رفع أزرار الـ CTA فوق آية اليوم لمنع CLS + بوابة مواسم موحدة · **R2:** كاش localStorage + شريط موحد | **نختار `R1`:** يمنع اهتزاز الأزرار نهائياً على الموبايل |
| `b2e5278a-4b22-4ebf-b4c9-bde53999f7e0` | Public schedules obscure season modes and transitions (`P2`) | [R1 Canvas](https://stitch.google.com/projects/3870372979504419695?node-id=e6c6dc7eaf79490dadaeac8be7022bc0) · [R2 Canvas](https://stitch.google.com/projects/3870372979504419695?node-id=34649518def6497d92e377f3a17ad37b) | **R1:** أداة Segmented (أسبوعي / موسمي) + بانر يوضح نوع الموسم (إيقاف/تبديل/إضافة) · **R2:** الإبقاء على `SwitchListTile` مع ملاحظة صغيرة | **نختار `R1`:** يوضح للمصلّي سبب تغير المواعيد دون لبس |
| `8c5b73b1-0631-4dfd-8fe5-52bcf9322214` | Missing last-updated schedule stamps vs St. Athanasius (`P2`) | [R1 Canvas](https://stitch.google.com/projects/9556553051603800698?node-id=d7478c279560461cbbb579259e9888f7) · [R2 Canvas](https://stitch.google.com/projects/9556553051603800698?node-id=fc0b7133cb9545209d880b7d4bdb2d77) | **R1:** حساب `آخر تحديث` في Pure Dart من `updatedAt` الموجودة بصفر قراءات إضافية · **R2:** مستند `meta/freshness` إضافي | **نختار `R1`:** يوفر قراءات Spark ولا يحتاج قواعد Firestore جديدة |
| `2e7b0825-2e20-4770-a711-09f4ed707f81` | Disconnected hall booking flow vs St. Athanasius (`P2`) | [R1 Canvas](https://stitch.google.com/projects/877178464069959489?node-id=00825729647949759a4f7f9d5fb452b0) · [R2 Canvas](https://stitch.google.com/projects/877178464069959489?node-id=be21029d90624744971aec511f8a3232) | **R1:** زر «احجز القاعة» يفتح `/contact` مع اختيار مسبق وحقلَي وقت المتوفى/المناسبة · **R2:** تضمين النموذج داخل صفحة تفاصيل القاعة | **نختار `R1`:** يحافظ على نموذج تواصل واحد نظيف بدون تكرار |

---

## 3. Phase 14 — استقرار لوحة الإدارة وتجربة RTL

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `7c7edd7a-929d-4d3e-ada4-307528179b99` | Destructive admin actions lack consistent safety guards (`P2`) | [R1 Canvas](https://stitch.google.com/projects/8498657575036884085?node-id=6726fb8bb20f41adb48a0886044e3c11) · [R2 Canvas](https://stitch.google.com/projects/8498657575036884085?node-id=0f4cfd761a4f428abc5f9a93ae9c5191) | **R1:** تأكيد `confirmNamedAction` + حماية bulk status + تنبيه استعادة الفئات · **R2:** تراجع داخل المسودة واستعادة متسلسلة | **نختار `R1`:** آمن وواضح ولا يمس `firestore.rules` |
| `71666689-8896-46b7-900a-97db2c61f2c4` | Admin forms hide or skip validation errors (`P2`) | [R1 Canvas](https://stitch.google.com/projects/12266646869415098869?node-id=b9484895221c4248ac8d183c81bdbd17) · [R2 Canvas](https://stitch.google.com/projects/12266646869415098869?node-id=6238947b2f324e4d8cf988028e312a1c) | **R1:** بطاقة ملخص أخطاء مشتركة تفتح اللوحات المطوية وتقفز للحقل · **R2:** تعديلات متفرقة في 7 شاشات | **نختار `R1`:** يلغي التكرار ويوحّد تجربة الخطأ في كل الأدمن |
| `a3721b4c-3f49-495b-a325-6a31ff39da55` | Arabic admin screens expose raw English errors (`P2`) | [R1 Canvas](https://stitch.google.com/projects/11232199933208105472?node-id=9f2d6cb0cbe240058a3743a8e9bb0b6e) · [R2 Canvas](https://stitch.google.com/projects/11232199933208105472?node-id=151588222f7c48d59acf8fcb013e6aab) | **R1:** فتح `ScheduleDatePreviewSheet` مع `AdminStreamErrorView` وإزالة الأكواد الإنجليزية · **R2:** snackbar فقط | **نختار `R1`:** أفضل بكثير لخدمة غير تقنيين على الموبايل |
| `ce38fc94-4df1-4f46-9e3f-d0d0c3258570` | Admin screens misreport visibility for hidden items (`P2`) | [R1 Canvas](https://stitch.google.com/projects/10218470538821175569?node-id=1404fd35965b42cc9df88ec6c62636c4) · [R2 Canvas](https://stitch.google.com/projects/10218470538821175569?node-id=b49128d117af427d9193c24a001a1726) | **R1:** مقيّم رؤية موحد `admin_visibility.dart` في Pure Dart مع شارات وروابط إصلاح · **R2:** فحوصات محلية | **نختار `R1`:** قابل للاختبار 100% في `lib/domain/` |
| `7a994cff-0e86-4914-9e9c-4b73cdb258f6` | Season setup fragments across five admin screens (`P2`) | [R1 Canvas](https://stitch.google.com/projects/17967711653661715301?node-id=2436ab94c0b347b797c3e90bae763e99) · [R2 Canvas](https://stitch.google.com/projects/17967711653661715301?node-id=f321d0a5e48c43039f57f6a20ee9ebb1) | **R1:** Wizard من 4 خطوات يستبدل الشاشات · **R2:** الإبقاء على `SeasonsHubScreen` مع إصلاح الافتراضيات وقائمة جاهزية وروابط سريعة | **نخالف Stitch ونختار `R2`:** أقل مخاطرة، أسرع مراجعة، ويحافظ على الشاشات المستقرة |
| `f39be9d4-169f-4e7b-bd1c-316632b421c5` | Admin forms and dialogs cramp mobile screens (`P2`) | [R1 Canvas](https://stitch.google.com/projects/3669969923341366110?node-id=84646a6983194da0805bba4395e1350d) · [R2 Canvas](https://stitch.google.com/projects/3669969923341366110?node-id=c690901454d0464fa5091e171472fa5a) | **R1:** أدوات `AdminResponsiveDialog` و`AdminResponsiveRow` + 3 تبويبات لـ `FeaturesEditor` · **R2:** Accordions + Bottom Sheets | **نختار `R1`:** يحل مشكلة 320px RTL بقطع قابلة لإعادة الاستخدام |
| `18d32635-b3db-4d4c-bd7d-8876b3ea9e4f` | Admin notifications mixes workflows and competing saves (`P2`) | [R1 Canvas](https://stitch.google.com/projects/6982807554284829976?node-id=e3e613110ba7471fac0781e2940a5bda) · [R2 Canvas](https://stitch.google.com/projects/6982807554284829976?node-id=6318ebef2e3144dda1e6aafdab40a39b) | **R1:** تقسيم إلى 3 تبويبات (مجدولة، تلقائية، سجل) وعزل الحفظ وإخفاء cron للمالك · **R2:** Modal composer | **نختار `R1`:** يمنع خلط الحفظ بين الإشعارات المجدولة والإعدادات العامة |

---

## 4. Phase 15 — المساعد الذكي وإدارة الـ AI

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `dd5467f3-0d31-4984-8fe3-bf914bc48cd0` | Assistant errors lack recovery and quota gating (`P1`) | [R1 Canvas](https://stitch.google.com/projects/10218558241079230451?node-id=6203fd24471b435a9c3e9a0620888129) · [R2 Canvas](https://stitch.google.com/projects/10218558241079230451?node-id=1ef024bf5032479782549e30154cf4bd) | **R1:** تصنيف أخطاء واضح + بطاقة استعادة بروابط الكنيسة + تعطيل الإرسال عند نفاد الحصة · **R2:** نموذج ثانوي + شريط ثابت | **نختار `R1`** (+ fallback النموذج الثانوي من `0958e56b`) |
| `4f3d931e-9532-4a53-b71d-1a9e2f3f4044` | Assistant admin exposes jargon and blocks editors (`P2`) | [R1 Canvas](https://stitch.google.com/projects/8707136718920397612?node-id=a472350a8ea94ebbb3f11bfcb9de2de6) · [R2 Canvas](https://stitch.google.com/projects/8707136718920397612?node-id=63ba929fda0a45cdb337e780c6b740b1) | **R1:** فصل إلى مستندات ومجموعات جديدة (`assistant_guidance`, `assistant_faqs`) · **R2:** الإبقاء على `settings/assistant` وتجميع الإرشاد للخدام وإخفاء حقول Gemini للمالك | **نخالف Stitch ونختار `R2`:** لا يكسر المخطط الحالي ولا يضخم `firestore.rules` |

---

## 5. Phase 16 — المحتوى المخصص وWCAG 2.2 واللمسات البصرية

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `b74df386-182b-41bf-b81f-318b50c6681e` | Admin features editor exposes conflicting visibility controls (`P2`) | [R1 Canvas](https://stitch.google.com/projects/16031215898632888437?node-id=3fecaa5b313144c89bdcdca77588ae84) · [R2 Canvas](https://stitch.google.com/projects/16031215898632888437?node-id=0ef16264efae42508aa79046af189634) | **R1:** تنبيهات تعارض متبادلة + إزالة مفتاح `dailyVerse` المكرر + `linkPicker` للبانر · **R2:** مركز رؤية أعلى الشاشة | **نختار `R1`:** أنظف ويحترم تقسيم `PR #278` |
| `1fa5ac19-e4e9-416c-b9a4-026c1c69cff3` | App shell lacks skip link and landmarks (`P1`) | [R1 Canvas](https://stitch.google.com/projects/6444629017457432936?node-id=58aa6e64ff2c4b8ea1613ec763083a13) · [R2 Canvas](https://stitch.google.com/projects/6444629017457432936?node-id=ba120b7986aa422f9c42738289de5ede) | **R1:** زر «تخطي للمحتوى» عند التركيز + أدوار `SemanticsRole` في `AppShell`/`PageBody`/`Footer` · **R2:** سجل معماري `LandmarkScope` | **نختار `R1`:** بسيط ومباشر وصديق لـ bundle الويب |
| `988185a3-9b73-460a-914d-69419d5bf437` | Input and chip borders fail non-text contrast (`P1`) | [R1 Canvas](https://stitch.google.com/projects/6925235844968389901?node-id=8327baa7c3424446b810814116c9a13a) · [R2 Canvas](https://stitch.google.com/projects/6925235844968389901?node-id=5332dd21c2c742db9628fb61783292f1) | **R1:** توكن `controlBorder` مضمون `>= 3.0:1` · **R2:** إعادة استخدام `muted` | **نختار `R1`:** فصل واضح بين الفواصل الزخرفية (`hairline`) وحدود الحقول |
| `0ae502ac-4a5f-478c-b063-6cdf91336d27` | Mobile touch targets fall below 48dp across routes (`P2`) | [R1 Canvas](https://stitch.google.com/projects/10216189821433936256?node-id=beb346910d714c4084fa365d7d5ef93c) · [R2 Canvas](https://stitch.google.com/projects/10216189821433936256?node-id=1f4d2f067abc46cd9c8de0dc2c32315a) | **R1:** إصلاح `theme.dart` وإزالة `VisualDensity.compact` · **R2:** نفس الإصلاحات + اختبارات انحدار تلقائية على `390x844` | **نخالف Stitch ونختار `R2`:** يضمن عدم عودة أي زر أصغر من `48dp` مستقبلاً |
| `c15ba995-494c-4471-a562-00a896832707` | Live badge and image viewer block pointer access (`P3`) | [R1 Canvas](https://stitch.google.com/projects/10619565945356515551?node-id=3e1be71dc56f42ff9eaae86c3f92ddab) | رفع مقياس `TopUtilityBar` لـ `2.0` + `24x24` للشارة + أزرار تكبير/تصغير بضغطة واحدة في عارض الصور | **نختار `R1`:** الوحيد والمكتمل |

---

## 6. Phase 18 (Optional) — توسّع تكافؤ المنافسين (بوابة المالك)

| Insight ID | العنوان & الأولوية | روابط Canvas | مقارنة سريعة (`R1` vs `R2`) | قرارنا المستقل |
|---|---|---|---|---|
| `d3d5f7d9-afed-4203-aa1c-dab9b82734ee` | Missing live broadcast hub vs St. Athanasius (`P2`) | [R1 Canvas](https://stitch.google.com/projects/12225651067681261823?node-id=588839f34fc5402eb27b68669b9321d4) · [R2 Canvas](https://stitch.google.com/projects/12225651067681261823?node-id=1d4206327a074b4281503ea0bdd1e928) | **R1:** صفحة `/live` مؤجلة (deferred) مع مشغل YouTube وقائمة القناة عند عدم البث · **R2:** أرشيف JSON عبر GitHub Action | **نختار `R1`:** بدون صيانة cron إضافية |
| `6d50d375-3c27-4b67-b39a-3cb1d31e78e9` | Missing parish news archive vs St. Athanasius (`P2`) | [R1 Canvas](https://stitch.google.com/projects/15879464910779682391?node-id=14ca82b478c843da8b41043da60f2b39) · [R2 Canvas](https://stitch.google.com/projects/15879464910779682391?node-id=663b08d44f8f4e2e89514cb140a3727a) | **R1:** صفحة `/news` مؤجلة تمتد فوق `alerts` الحالية · **R2:** مجموعة `news_posts` جديدة بالكامل | **نختار `R1`:** يتجنب إنشاء مجموعة Firestore جديدة |
| `6cffc68b-9482-4cc0-8dba-a7dac718028c` | No embedded media blocks vs St. Athanasius (`P2`) | [R1 Canvas](https://stitch.google.com/projects/8923955341565201461?node-id=06e95052adc6498382b45c1d43e6f14b) · [R2 Canvas](https://stitch.google.com/projects/8923955341565201461?node-id=17922a6f0c0f48d3b08cbe22cd8762b6) | **R1:** block `media` في الصفحات المخصصة بواجهة click-to-load لـ YouTube/SoundCloud/Drive · **R2:** مشغل modal موحد | **نختار `R1`:** أبسط وأخف على ميزانية قواعد Firestore |

---

## 7. مرفوضة / منفذة مسبقاً (أرشيف روابطها في `DISMISSED-AND-CLOSED.md`)

تشمل بقية الـ 38 insight:
- **منفذة:** `c8ddf0fe` (Phase 10 PR #288)
- **مكررة:** `0958e56b` (دمجت في `dd5467f3`)
- **محمية / CMS:** `c698783f`, `49e4b082`, `517c29c9`
- **Loop 10 ديسكتوب-فقط (6 insights):** `06643266`, `277cf2ac`, `76eb75da`, `c1a1a9ec`, `f43c207c`, `febf28a6`

*(كل روابط Canvas الخاصة بها موجودة كاملة في [DISMISSED-AND-CLOSED.md](DISMISSED-AND-CLOSED.md).)*
