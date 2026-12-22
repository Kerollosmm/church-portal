import 'package:material_ui/material_ui.dart';

import '../domain/rules.dart' show toArabicDigits;

export '../domain/bidi.dart' show ltrIsolate;

/// Minimal in-app localisation: Arabic (default, RTL) and English.
const Map<String, List<String>> _strings = {
  'appName': ['كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود',
      'St. Maximus & Domadius and St. Moses the Black Church'],
  'appShort': ['كنيسة مكسيموس ودوماديوس', 'St. Maximus & Domadius Church'],
  'logoLabel': ['ختم الكنيسة', 'Church seal'],
  'home': ['الرئيسية', 'Home'],
  'about': ['عن الكنيسة', 'About'],
  'massSchedule': ['مواعيد القداسات', 'Mass times'],
  'education': ['التربية الكنسية', 'Church education'],
  'activities': ['الأنشطة', 'Activities'],
  'publicServices': ['الخدمات العامة', 'Public services'],
  'donations': ['التبرعات', 'Donations'],
  'contact': ['تواصل معنا', 'Contact us'],
  'ask': ['اسأل الكنيسة', 'Ask the church'],
  'news': ['الأخبار والإعلانات', 'Parish news'],
  'newsShort': ['الأخبار', 'News'],
  'viewNewsArchive': ['أرشيف الأخبار والإعلانات', 'News archive'],
  'services': ['الخدمات', 'Services'],
  'more': ['المزيد', 'More'],
  'language': ['English', 'العربية'],
  'learnMore': ['اعرف المزيد', 'Learn more'],
  'nextMass': ['القداس القادم', 'Next liturgy'],
  'nextPrayer': ['الصلاة القادمة', 'Next service'],
  'happeningNow': ['يُقام الآن', 'Happening now'],
  'untilTime': ['حتى {t}', 'Until {t}'],
  'validUntilPill': ['حتى {d}', 'Until {d}'],
  'currentlyPaused': ['متوقف حاليًا', 'Currently paused'],
  'factValidity': ['فترة السريان', 'Active window'],
  'validFromDate': ['من {d}', 'From {d}'],
  'validUntilDate': ['حتى {d}', 'Until {d}'],
  'notHeldToday': ['لا يُقام اليوم', 'Not held today'],
  'today': ['اليوم', 'Today'],
  'tomorrow': ['غدًا', 'Tomorrow'],
  'copticDate': ['التاريخ القبطي', 'Coptic date'],
  'eveOf': ['ليلة {d}', 'Eve of {d}'],
  'tonight': ['الليلة', 'Tonight'],
  'liveNow': ['بث مباشر الآن من الكنيسة', 'Live now from the church'],
  'todayStagedLiveBanner': [
    'يوجد بث مُعلَّق من تجهيز الموسم سيُفعَّل عند بداية الموسم دون تغيير الإعدادات الحالية الآن. تعديل رابط البث أو وقت إيقافه هنا يُلغي الجزء المُعلَّق المقابل.',
    'A staged live stream from the season preparation will activate when the season starts, without changing the current settings now. Editing the stream link or its end time here cancels the matching staged part.'
  ],
  'liveBadge': ['مباشر', 'Live'],
  'watchLive': ['شاهد البث', 'Watch live'],
  'todayEvent': ['حدث اليوم', "Today's event"],
  'todayFeast': ['عيد اليوم', "Today's feast"],
  'todayProgramme': ['اليوم في الكنيسة', 'Today at church'],
  'tonightProgramme': ['الليلة في الكنيسة', 'Tonight at church'],
  'todayCommemoration': ['تذكار اليوم', "Today's commemoration"],
  'speakerLabel': ['المتكلم', 'Speaker'],
  'topicLabel': ['الموضوع', 'Topic'],
  'choirLabel': ['الكورال', 'Choir'],
  'audienceLabel': ['الفئة', 'Audience'],
  'programPdf': ['البرنامج / الكتيب', 'Programme / booklet'],
  'parallelAt': ['وفي نفس الوقت: {v}', 'At the same time: {v}'],
  'parallelThen': ['وبعدها {t}: {v}', 'Then at {t}: {v}'],
  'allAudiences': ['كل الفئات', 'Everyone'],
  'showAllAudiences': ['إظهار كل الفئات', 'Show all audiences'],
  'noAudienceServices': [
    'لا توجد مواعيد مطابقة لهذه الفئة في هذا الموسم',
    'No services match this audience in this season',
  ],
  'allCategories': ['الكل', 'All'],
  'katamerosCredit': ['المصدر: القطمارس (katameros.app)', 'Source: Katameros (katameros.app)'],
  'readReadings': ['اقرأ القراءات', 'Read the readings'],
  'readings': ['قراءات اليوم', 'Daily readings'],
  'inDays': ['بعد {n} أيام', 'In {n} days'],
  'inTwoDays': ['بعد يومين', 'In 2 days'],
  'inManyDays': ['بعد {n} يومًا', 'In {n} days'],
  'inZeroOrHundredDays': ['بعد {n} يوم', 'In {n} days'],
  'notHeldOn': ['لا يُقام {d}', 'Not held {d}'],
  'dayCountOne': ['يوم واحد', '1 day'],
  'dayCountTwo': ['يومين', '2 days'],
  'dayCountFew': ['{n} أيام', '{n} days'],
  'dayCountMany': ['{n} يومًا', '{n} days'],
  'dayCountZeroOrHundred': ['{n} يوم', '{n} days'],
  'startsIn': ['يبدأ بعد {t}', 'Starts in {t}'],
  'hoursShort': ['س', 'h'],
  'minutesShort': ['د', 'min'],
  'noUpcoming': ['لا توجد قداسات قادمة خلال الأسبوع', 'No upcoming liturgies this week'],
  'fullSchedule': ['الجدول الكامل', 'Full schedule'],
  'seasonActive': ['جدول موسمي مُفعّل: {s}', 'Seasonal schedule in effect: {s}'],
  'openInMaps': ['افتح في خرائط جوجل', 'Open in Google Maps'],
  'directions': ['الاتجاهات (GPS)', 'Directions (GPS)'],
  'copyAddress': ['نسخ العنوان', 'Copy address'],
  'location': ['موقع الكنيسة', 'Church location'],
  'mapTapToInteract': ['اضغط للتفاعل مع الخريطة', 'Click to interact with map'],
  'mapLockScroll': ['قفل الخريطة للتمرير', 'Lock map for scrolling'],
  'ourStory': ['قصتنا', 'Our story'],
  'directory': ['دليل الخدمات', 'Service directory'],
  'friday': ['الجمعة', 'Friday'],
  'sunday': ['الأحد', 'Sunday'],
  'wednesday': ['الأربعاء', 'Wednesday'],
  'saturday': ['السبت', 'Saturday'],
  'otherDays': ['باقي الأيام', 'Other days'],
  'vespersPraise': ['صلوات العشية والتسبحة', 'Vespers & Midnight Praise'],
  'holySeasons': ['المواسم والأعياد الكنسية', 'Liturgical seasons & feasts'],
  'churchSeasons': ['المواسم الكنسية', 'Liturgical seasons'],
  'holySeasonsHint': ['عرض مواعيد أسبوع الآلام والأعياد والأصوام والنهضات الروحية', 'Show Holy Week, feast, fast and revival times'],
  'regularSchedule': ['الجدول الأسبوعي', 'Weekly schedule'],
  'viewWeeklySchedule': ['عرض الجدول الأسبوعي', 'View weekly schedule'],
  'activeNow': ['مُفعّل الآن', 'Active now'],
  'lastUpdated': ['آخر تحديث', 'Last updated'],
  'noCurrentSeasons': ['لا توجد مواسم حالية', 'No current seasons'],
  'nextSeasonLine': ['الموسم القادم: {name} — يبدأ {date}', 'Next season: {name} — starts {date}'],
  'seasonPendingBody': [
    'لم تُضَف مواعيد هذا الموسم بعد؛ يُرجى المراجعة لاحقًا أو الاطلاع على الجدول الأسبوعي والمناسبات القادمة.',
    'Services for this season have not been posted yet. Check back soon or view the weekly schedule and upcoming special services.',
  ],
  'specialServices': ['صلوات ومناسبات كنسية قادمة', 'Upcoming special liturgical services'],
  'place': ['المكان', 'Place'],
  'noItems': ['لا يوجد محتوى هنا حاليًا', 'Nothing here yet'],
  'loadError': ['تعذّر تحميل المحتوى الآن', 'Could not load data'],
  'retry': ['إعادة المحاولة', 'Retry'],
  'loadingPage': ['جارٍ تحميل الصفحة…', 'Loading page…'],
  'history': ['تاريخ الكنيسة', 'History'],
  'altars': ['المذابح', 'Altars'],
  'churchMilestones': ['محطات الكنيسة', 'Church milestones'],
  'patronSaints': ['شفعاء الكنيسة', 'Patron saints'],
  'feast': ['العيد', 'Feast'],
  'priests': ['الآباء الكهنة', 'Our priests'],
  'aboutJumpHistory': ['التاريخ', 'History'],
  'aboutJumpMilestones': ['المحطات', 'Milestones'],
  'aboutJumpSaints': ['الشفعاء', 'Saints'],
  'aboutJumpPriests': ['الكهنة', 'Priests'],
  'departedPriests': ['الآباء المتنيحون', 'Departed fathers'],
  'ordained': ['تاريخ الرسامة', 'Ordained'],
  'hegumenSince': ['رتبة القمصية', 'Hegumen since'],
  'departedOn': ['تاريخ النياحة', 'Departed'],
  'hegumen': ['القمص', 'Hegumen'],
  'priest': ['القس', 'Priest'],
  'stage': ['المرحلة', 'Stage'],
  'facebook': ['فيسبوك', 'Facebook'],
  'whatsapp': ['واتساب', 'WhatsApp'],
  'youtube': ['يوتيوب (البث المباشر)', 'YouTube (live)'],
  'whatsappChannel': ['قناة واتساب', 'WhatsApp channel'],
  'call': ['اتصال', 'Call'],
  'book': ['احجز', 'Book'],
  'facilities': ['المرافق والخدمات', 'Facilities & services'],
  'phones': ['أرقام التليفون', 'Phone numbers'],
  'social': ['تابعنا', 'Follow us'],
  'address': ['العنوان', 'Address'],
  'transport': ['المواصلات', 'Getting here'],
  'contactForm': ['راسلنا', 'Send us a message'],
  'name': ['الاسم', 'Name'],
  'phone': ['رقم الموبايل', 'Mobile number'],
  'email': ['البريد الإلكتروني', 'Email'],
  'emailOptional': ['البريد الإلكتروني (اختياري)', 'Email (optional)'],
  'contactMethodHint': [
    'أدخل رقم الموبايل أو البريد الإلكتروني للتواصل معك',
    'Enter a mobile number or email so we can reply',
  ],
  'message': ['رسالتك', 'Your message'],
  'send': ['إرسال', 'Send'],
  'sending': ['جارٍ الإرسال…', 'Sending…'],
  'contactRetryingIn': [
    'جارٍ إعادة محاولة الإرسال خلال {t} ثانية… رسالتك محفوظة في النموذج.',
    'Retrying send in {t}s… your message is still in the form.',
  ],
  'sent': ['تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.', 'Message sent. Thank you — we will get back to you soon.'],
  'sentAnonymous': [
    'تم إرسال رسالتك دون ذكر الاسم. شكرًا لك؛ لن نتمكن من الرد عليك لعدم حفظ بيانات تواصل.',
    'Your anonymous message has been sent. Thank you — no contact details were stored, so we cannot reply.',
  ],
  'sentBooking': [
    'تم إرسال طلب حجز ({occasion}) بتاريخ {date}. سيتواصل معك مكتب الكنيسة لتأكيد الموعد.',
    'Booking request ({occasion}) for {date} sent. The church office will contact you to confirm.',
  ],
  'sentBookingDateOnly': [
    'تم إرسال طلب الحجز بتاريخ {date}. سيتواصل معك مكتب الكنيسة لتأكيد الموعد.',
    'Booking request for {date} sent. The church office will contact you to confirm.',
  ],
  'retryingAutomatically': ['جارٍ إعادة المحاولة تلقائيًا…', 'Retrying automatically…'],
  'sendTimeoutRetry': [
    'لم نتمكن من تأكيد وصول رسالتك بسبب ضعف الاتصال، وقد تصل لاحقًا. لا تُعِد إرسالها (رسالتك ما زالت في النموذج)، واتصل بمكتب الكنيسة للتأكد من وصولها.',
    'We could not confirm that your message arrived (weak connection); it may still arrive. Please do not send it again (it is still in the form) — call the church office to check.'
  ],
  'sendFailed': [
    'تعذّر إرسال الرسالة (بياناتك ما زالت محفوظة في النموذج). راجعها وحاول مرة أخرى أو اتصل بنا.',
    'Could not send your message (your draft is still in the form). Review your details and try again, or call us.',
  ],
  'contactQueuedOffline': [
    'تم حفظ رسالتك وستُرسَل تلقائيًا عند عودة الاتصال بالإنترنت — يُرجى إبقاء التطبيق مفتوحًا.',
    'Saved — it will be sent when internet returns. Keep the app open.'
  ],
  'contactQueuedFailed': [
    'تعذّر إرسال رسالتك المحفوظة عند عودة الاتصال — يُرجى مراجعتها والمحاولة مرة أخرى.',
    'Could not send your queued message when internet returned. You can review and resend it.'
  ],
  'contactUnverifiedPrevious': [
    'قد لا تكون رسالتك السابقة قد أُرسلت — يُرجى الاتصال بالكنيسة للتأكد.',
    'Your previous message may not have been sent — please call the church to confirm'
  ],
  'offlineBanner': [
    'لا يوجد اتصال بالإنترنت — يتم عرض البيانات المحفوظة',
    'You are offline — showing saved data'
  ],
  'contactUnavailable': ['النموذج غير متاح حاليًا — برجاء الاتصال بنا هاتفيًا.', 'The form is unavailable right now — please call us.'],
  'rateLimited': ['برجاء الانتظار {t} ثانية قبل إرسال رسالة أخرى.', 'Please wait {t} seconds before sending another message.'],
  'errNameEmpty': ['اكتب اسمك', 'Please enter your name'],
  'errNameTooShort': ['الاسم قصير جدًا (على الأقل حرفان)', 'Name is too short (at least 2 characters)'],
  'errNameTooLong': ['الاسم طويل جدًا (بحد أقصى ٨٠ حرفًا)', 'Name is too long (maximum 80 characters)'],
  'errPhone': ['رقم مصري غير صحيح (مثال: \u2066٠١٠١٢٣٤٥٦٧٨\u2069)', 'Invalid Egyptian number (e.g. 01012345678)'],
  'errEmail': ['بريد إلكتروني غير صحيح', 'Invalid email address'],
  'errPhoneOrEmail': ['أدخل رقم الموبايل أو البريد الإلكتروني', 'Enter a mobile number or an email'],
  'errFormSummary': ['يرجى مراجعة الحقول المطلوبة أعلاه', 'Please review the required fields above'],
  'errMessageEmpty': ['اكتب رسالتك', 'Please enter your message'],
  'errMessageTooShort': ['الرسالة قصيرة جدًا (على الأقل ٥ أحرف)', 'Message is too short (at least 5 characters)'],
  'errMessageTooLong': ['الرسالة طويلة جدًا (بحد أقصى ١٠٠٠ حرف)', 'Message is too long (maximum 1000 characters)'],
  'phoneHelper': ['مثال: \u2066٠١٠١٢٣٤٥٦٧٨\u2069 أو رقم أرضي (يقبل \u2066+٢٠\u2069)', 'e.g. 01012345678 or landline (+20 accepted)'],
  'messageHelper': ['على الأقل ٥ أحرف', 'At least 5 characters'],
  'privacyNotice': [
    'خصوصيتك: اسمك وبيانات التواصل ورسالتك يطّلع عليها فقط الآباء الكهنة وسكرتارية الكنيسة المفوَّضون، لغرض الرد عليك فقط، ولا تتم مشاركتها مع أي جهة أخرى. تُحفَظ الرسائل على خدمة Google Firebase السحابية، وقد تكون خوادمها خارج مصر.',
    'Your privacy: your name, contact details and message are read only by the church\'s authorized clergy and secretariat, solely to reply to you, and are never shared with anyone else. Messages are stored on Google Firebase cloud servers, which may be outside Egypt.'
  ],
  'consentLabel': ['أوافق على استخدام بياناتي للرد على رسالتي', 'I agree to my details being used to reply to my message'],
  'errConsent': ['برجاء الموافقة على إشعار الخصوصية لإرسال الرسالة', 'Please accept the privacy notice to send your message'],
  'openPage': ['افتح الصفحة', 'Open page'],
  'facebookPage': ['صفحة الفيسبوك', 'Facebook page'],
  'youtubeChannel': ['قناة اليوتيوب', 'YouTube channel'],
  'instagram': ['إنستغرام', 'Instagram'],
  'otherFacilities': ['مرافق أخرى', 'Other facilities'],
  'offlineData': ['تعرض البيانات المحفوظة مع التطبيق', 'Showing bundled content'],
  'ages': ['الأعمار', 'Ages'],
  'schedule': ['المواعيد', 'Schedule'],
  'askTitle': ['اسأل الكنيسة', 'Ask the church'],
  'askUnavailable': ['المساعد غير متاح حاليًا.', 'The assistant is not available right now.'],
  'askErrorOffline': [
    'لا يوجد اتصال بالإنترنت حاليًا. يُرجى التحقق من الاتصال والمحاولة مرة أخرى، أو التواصل معنا.',
    'You appear to be offline right now. Check your connection and try again, or contact us.',
  ],
  'askErrorOverloaded': [
    'المساعد مشغول حاليًا بسبب كثرة الطلبات. يُرجى الانتظار قليلًا والمحاولة مرة أخرى، أو التواصل معنا.',
    'The assistant is busy right now due to high demand. Please wait a moment and try again, or contact us.',
  ],
  'askErrorTimeout': [
    'استغرق الرد وقتًا أطول من المعتاد بسبب بطء الاتصال. يُرجى المحاولة مرة أخرى، أو التواصل معنا مباشرة.',
    'The reply took too long on a slow connection. Please try again, or contact us directly.',
  ],
  'askErrorThrottled': [
    'الخدمة غير متاحة مؤقتًا على هذا الجهاز. يمكنك التواصل مع الكنيسة مباشرة عبر صفحة التواصل.',
    'The assistant is temporarily unavailable on this device. You can reach the church directly via the contact page.',
  ],
  'askErrorUnconfigured': [
    'المساعد غير مُفعَّل في هذا الإصدار من التطبيق. يمكنك التواصل مع الكنيسة مباشرة عبر صفحة التواصل.',
    'The assistant is not configured in this build. You can reach the church directly via the contact page.',
  ],
  'askErrorGeneric': [
    'حدث خطأ وتعذّر الرد حاليًا. يُرجى المحاولة مرة أخرى، أو التواصل معنا.',
    'Something went wrong and we could not answer right now. Please try again, or contact us.',
  ],
  'admin': ['لوحة التحكم', 'Admin'],
  'password': ['كلمة المرور', 'Password'],
  'notFound': ['الصفحة غير موجودة', 'Page not found'],
  'notFoundDesc': [
    'قد يكون الرابط قديمًا أو تم نقله. يمكنك العودة للرئيسية أو البحث في الموقع.',
    'This link may be outdated or moved. You can return home or search the site.',
  ],
  'backHome': ['العودة للرئيسية', 'Back to home'],
  'exitAppConfirm': ['اضغط مرة أخرى للخروج من التطبيق', 'Press back again to exit the app'],
  'rights': ['جميع الحقوق محفوظة', 'All rights reserved'],
  'quickLinks': ['روابط سريعة', 'Quick links'],
  'denomination': ['الكنيسة القبطية الأرثوذكسية', 'Coptic Orthodox Church'],
  'churchServices': ['خدمات الكنيسة', 'Church services'],
  'navChurch': ['الكنيسة', 'The church'],
  'aboutChurchCta': ['تعرّف على الكنيسة', 'About the church'],
  'getInTouch': ['تواصل', 'Get in touch'],
  'dir_readings': ['قراءات القطمارس والسنكسار اليومية', "Today's Katameros and Synaxarium readings"],
  'dir_mass': ['جدول القداسات والعشيات والمواسم', 'Liturgies, vespers and seasons'],
  'dir_edu': ['مدارس الأحد واجتماعات كل المراحل', 'Sunday school and meetings for every age'],
  'dir_act': ['الكورالات والألحان والشباب وإعداد الخدام', 'Choirs, hymns, youth and servant training'],
  'dir_services': ['خدمة الأنبا أبرآم والخدمات العامة', 'Anba Abraam service and public services'],
  'dir_about': ['التاريخ والشفعاء والآباء الكهنة', 'History, patron saints and priests'],
  'dir_contact': ['التليفونات والخريطة والمواصلات', 'Phones, map and directions'],
  'dir_ask': ['مساعد ذكي يجيب عن أسئلتك', 'Smart assistant for your questions'],
  'menu': ['القائمة', 'Menu'],
  'search': ['بحث', 'Search'],
  'otherStages': ['مراحل واجتماعات أخرى', 'Other stages & meetings'],
  'showAllAlerts': ['عرض كل التنبيهات والإعلانات ({n})', 'Show all notices & announcements ({n})'],
  'showFewerAlerts': ['عرض أقل', 'Show fewer'],
  'sectionUnavailable': ['هذا القسم غير متاح حاليًا', 'This section is not available right now'],
  'sectionUnavailableHint': ['أوقفت إدارة الموقع هذا القسم مؤقتًا. يمكنك التواصل مع الكنيسة للاستفسار.', 'The church has switched this section off for now. Please contact the church with any questions.'],
  'bishop': ['الأسقف', 'Bishop'],
  'updatedBy': ['آخر تعديل {t} — {u}', 'Updated {t} — {u}'],
  'unconfirmed': ['غير مؤكد', 'Unconfirmed'],
  'close': ['إغلاق', 'Close'],
  'enlargeImage': ['تكبير الصورة', 'Enlarge image'],
  'imageTooLarge': ['الصورة كبيرة جدًا حتى بعد الضغط (الحد ٧٠٠ ك.ب)', 'Image too large even after compression (limit 700 KB)'],
  'imageEmpty': ['ملف فارغ', 'Empty file'],
  'ok': ['موافق', 'OK'],
  'heroTitleAr': ['العنوان الرئيسي (عربي)', 'Hero title (Arabic)'],
  'heroTitleEn': ['العنوان الرئيسي (إنجليزي)', 'Hero title (English)'],
  'heroSubtitleAr': ['العنوان الفرعي (عربي)', 'Hero subtitle (Arabic)'],
  'heroSubtitleEn': ['العنوان الفرعي (إنجليزي)', 'Hero subtitle (English)'],
  'bannerAr': ['نص الإعلان (عربي)', 'Banner text (Arabic)'],
  'bannerEn': ['نص الإعلان (إنجليزي)', 'Banner text (English)'],
  'bannerLink': ['رابط الإعلان (اختياري)', 'Banner link (optional)'],
  'themeColors': ['تعديل ألوان ثيم', 'Edit a theme’s colours'],
  'copy': ['نسخ', 'Copy'],
  'role': ['الصلاحية', 'Role'],
  'backTo': ['العودة إلى {s}', 'Back to {s}'],
  'details': ['التفاصيل', 'Details'],
  'itemUnavailable': ['هذه الصفحة غير متاحة حاليًا', 'This page is not available'],
  'itemUnavailableHint': ['ربما أُخفي هذا العنصر أو لم تُفعَّل صفحة تفاصيله بعد.',
      'This item may be hidden, or its details page is not switched on yet.'],
  'moreInfo': ['معلومات إضافية', 'More information'],
  'photos': ['الصور', 'Photos'],
  'photoOf': ['صورة {n} — {s}', 'Photo {n} — {s}'],
  'contactRegister': ['التواصل والتسجيل', 'Contact & registration'],
  'itemLinks': ['الروابط والصفحات', 'Links & pages'],
  'factDay': ['اليوم', 'Day'],
  'factTime': ['الموعد', 'Time'],
  'factNotes': ['ملاحظات', 'Notes'],
  'factHours': ['ساعات العمل', 'Hours'],
  'factYear': ['السنة', 'Year'],
  'factGregorian': ['بالتقويم الميلادي', 'Gregorian date'],
  'keyFacts': ['المعلومات الأساسية', 'Key information'],
  'addToCalendar': ['أضف إلى التقويم', 'Add to calendar'],
  'addToCalendarMenu': ['إضافة للتقويم', 'Add to calendar'],
  'addToCalendarUntil': ['أضف للتقويم (حتى {d})', 'Add to calendar (until {d})'],
  'cardActionsHint': ['اضغط مطولاً للإضافة للتقويم أو المشاركة', 'Long-press to add to calendar or share'],
  'share': ['مشاركة', 'Share'],
  'shareLink': ['مشاركة الرابط', 'Share link'],
  'shareWhatsapp': ['مشاركة على واتساب', 'Share on WhatsApp'],
  'linkCopied': ['تم نسخ الرابط', 'Link copied'],
  'linkCopyFailed': ['تعذّر نسخ الرابط: {u}', 'Could not copy the link: {u}'],
  'addressCopyFailed': ['تعذّر نسخ العنوان: {a}', 'Could not copy the address: {a}'],
  'shareCancelledHint': ['لم تكتمل المشاركة', 'Share did not complete'],
  'relatedItems': ['من نفس القسم', 'More in this section'],
  'whatsappGroup': ['مجموعة واتساب', 'WhatsApp group'],
  'youtubeLink': ['يوتيوب', 'YouTube'],
  'footerPhones': ['أرقام الكنيسة', 'Church phone numbers'],
  'opt_mass': ['قداس إلهي', 'Divine Liturgy'],
  'opt_vespers': ['صلاة عشية', 'Vespers'],
  'opt_praise': ['تسبحة نصف الليل', 'Midnight Praise'],
  'opt_other': ['أخرى', 'Other'],
  'opt_departed': ['متنيح', 'Departed'],
  'opt_hegumen': ['قمص', 'Hegumen'],
  'opt_priest': ['قس', 'Priest'],
  'opt_main': ['المذبح الرئيسي', 'Main altar'],
  'opt_second': ['المذبح الثاني', 'Second altar'],
  'opt_annex': ['مذبح فرعي', 'Annex altar'],
  'opt_service': ['خدمة', 'Service'],
  'opt_nursery': ['حضانة', 'Nursery'],
  'opt_employment': ['توظيف', 'Employment'],
  'opt_halls': ['قاعات', 'Halls'],
  'opt_angels': ['ملائكة (حضانة)', 'Angels (kindergarten)'],
  'opt_primary': ['ابتدائي', 'Primary'],
  'opt_preparatory': ['إعدادي', 'Preparatory'],
  'opt_secondary': ['ثانوي', 'Secondary'],
  'opt_youth': ['شباب', 'Youth'],
  'opt_university': ['جامعة', 'University'],
  'opt_graduates': ['خريجين', 'Graduates'],
  'opt_family': ['أسرة', 'Family'],
  'opt_men': ['رجال', 'Men'],
  'opt_women': ['سيدات', 'Women'],
  'opt_elderly': ['كبار السن', 'Elderly'],
  'opt_choir': ['كورال', 'Choir'],
  'opt_hymns': ['ألحان', 'Hymns'],
  'opt_servants': ['إعداد خدام', 'Servants'],
  'opt_media': ['إعلام', 'Media'],
  'opt_drama': ['مسرح', 'Drama'],
  'opt_scouts': ['كشافة', 'Scouts'],
  'opt_deacons': ['شمامسة', 'Deacons'],
  'opt_bible': ['الكتاب المقدس', 'Bible study'],
  'opt_sports': ['رياضة', 'Sports'],
  'opt_exhibitions': ['معارض', 'Exhibitions'],
  'opt_holy_week': ['أسبوع الآلام (البصخة المقدسة)', 'Holy Week (Holy Pascha)'],
  'opt_all': ['كل الصفحات', 'Every page'],
  'opt_home': ['الصفحة الرئيسية فقط', 'Home only'],
  'opt_off': ['إيقاف', 'Off'],
  'opt_fixed': ['ساعة ثابتة', 'Fixed time'],
  'opt_sunset': ['غروب الشمس (موقع الكنيسة)', 'Sunset (church location)'],
  'opt_pascha': ['عيد القيامة المجيد', 'Feast of the Resurrection'],
  'opt_nativity': ['عيد الميلاد المجيد', 'Feast of the Nativity'],
  'opt_revival_maximus': ['نهضة القديسين مكسيموس ودوماديوس', 'Revival of Saints Maximus & Domadius'],
  'opt_revival_moses': ['نهضة القوي الأنبا موسى الأسود', 'Revival of the Strong Saint Moses the Black'],
  'opt_summer': ['الصيف', 'Summer'],
  'opt_epiphany': ['عيد الغطاس المجيد', 'Feast of the Epiphany'],
  'opt_marian': ['مواسم السيدة العذراء (صومها وأعيادها)', 'Marian seasons (the Virgin\'s fast and feasts)'],
  'opt_fast': ['الأصوام (عام: صوم الميلاد، صوم الرسل…)', 'Fasts (general: the Nativity fast, Apostles\'…)'],
  'opt_great_lent': ['الصوم الكبير المقدس', 'Great Lent'],
  'opt_jonah_fast': ['صوم يونان', "Jonah's Fast"],
  'opt_apostles': ['صوم الآباء الرسل', 'The Apostles\' fast'],
  'opt_kiahk': ['شهر كيهك (التسبحة الكيهكية)', 'The month of Kiahk (Kiahk praises)'],
  'opt_nayrouz': ['النيروز وعيد الصليب', 'El-Nayrouz & the Feast of the Cross'],
  'opt_avatar': ['دائرة (صورة شخص)', 'Avatar (round, a person)'],
  'opt_card': ['بطاقة (الصورة كاملة)', 'Card (whole picture)'],
  'opt_banner': ['شريط عريض', 'Banner (full width)'],
  'heroAccent': ['أهلاً بكم في', 'Welcome to'],
  'accent_about': ['كنيستنا', 'Our church'],
  'accent_schedule': ['تعالوا نصلّي', 'Come, let us pray'],
  'accent_education': ['نتعلّم معًا', 'Learning together'],
  'accent_activities': ['نخدم معًا', 'Serving together'],
  'accent_services': ['لخدمتكم', 'At your service'],
  'accent_contact': ['يسعدنا تواصلكم', 'We would love to hear from you'],
  'accent_ask': ['اسألنا', 'Ask us'],
  'accent_saint': ['من سير القديسين', 'Lives of the saints'],
  'accent_priest': ['آباؤنا', 'Our fathers'],
  'accent_milestone': ['قصتنا', 'Our story'],
  'accent_item': ['كنيستنا', 'Our church'],
  'accentPatrons': ['شفعاء', 'The patrons of'],
  'patronsOfOurChurch': ['كنيستنا', 'our church'],
  'accentStory': ['محطات', 'Milestones'],
  'accentServices': ['كل ما تحتاجه', 'Everything you need'],
  'accentLocation': ['تعالوا زورونا', 'Come and visit'],
  'footerSignature': ['كنيسة مكسيموس ودوماديوس والقوي الأنبا موسى الأسود - العصافرة ٤٥',
      'Church of Sts Maximus & Domadius and the Strong Anba Moussa the Black – El-Asafra 45'],
  'dailyVerse': ['آية اليوم', 'Verse of the day'],
  'dailyVerseText': ['نص الآية (بالعربية)', 'Verse text (Arabic)'],
  'dailyVerseRef': ['الشاهد (مثال: يوحنا ٣: ١٦)', 'Reference (e.g. يوحنا ٣: ١٦)'],
  'errorReporting': ['إرسال تقارير الأخطاء (Sentry)', 'Send error reports (Sentry)'],
  'heroShowAddress': ['إظهار العنوان في الواجهة', 'Show address in hero'],
  'heroMotion': ['حركة الواجهة والفيديو', 'Hero motion & video'],
  'heroSeasonTint': ['لون الموسم على صورة الواجهة', 'Season colour on the hero picture'],
  'featuredPagesTitle': ['صفحات مميزة', 'Featured pages'],
  'categoryEmpty': ['لا توجد عناصر في هذا القسم بعد', 'Nothing in this section yet'],
  'pageEmptyContent': ['لا يوجد محتوى في هذه الصفحة بعد', 'No content on this page yet'],
  'donationTitle': ['بيانات التبرع', 'Donation details'],
  'donationBank': ['اسم البنك', 'Bank name'],
  'donationAccount': ['الحساب البنكي', 'Bank account'],
  'donationIban': ['رقم الآيبان (IBAN)', 'IBAN'],
  'donationInstapay': ['إنستاباي', 'InstaPay'],
  'donationWallet': ['محفظة الموبايل', 'Mobile wallet'],
  'donationVodafoneCash': ['فودافون كاش / محفظة الموبايل', 'Vodafone Cash / Mobile wallet'],
  'donationWarningTitle': ['تنبيه مهم', 'Important notice'],
  'donationDisplayOnly': ['للعلم فقط: لا يتم أي دفع عبر الموقع.', 'For information only: no payment is made on this site.'],
  'copied': ['تم النسخ', 'Copied'],
  'contactCategory': ['نوع الرسالة', 'Message type'],
  'bookingType': ['نوع المناسبة', 'Occasion'],
  'preferredDate': ['التاريخ المفضل', 'Preferred date'],
  'preferredDateHint': ['اختر التاريخ', 'YYYY-MM-DD'],
  'pickDate': ['اختر التاريخ', 'Pick a date'],
  'preferredTime': ['الوقت المفضل', 'Preferred time'],
  'pickTime': ['اختر الوقت', 'Pick a time'],
  'deceasedName': ['اسم المنتقل', 'Deceased name'],
  'deceasedNameHint': ['أدخل اسم المنتقل', 'Enter the name of the deceased'],
  'bookHall': ['حجز قاعة', 'Book hall'],
  'sendAnonymously': ['إرسال دون ذكر الاسم', 'Send anonymously'],
  'anonymousHint': [
    'لن يُحفَظ اسمك أو رقمك أو بريدك على الإطلاق، ولذلك لن نستطيع الرد عليك. لتبقى مجهولًا لا تكتب داخل الرسالة ما يدل على شخصيتك.',
    'Your name, phone and email are not stored at all, so we cannot reply to you. To stay anonymous, leave anything that identifies you out of the message.'
  ],
  'privacyNoticeAnon': [
    'خصوصيتك: تُرسَل هذه الرسالة دون أي بيانات شخصية؛ يُحفَظ نص الرسالة فقط ويطّلع عليه الآباء الكهنة وسكرتارية الكنيسة المفوَّضون لغرض المتابعة فقط، ولا تتم مشاركته مع أي جهة أخرى. تُحفَظ الرسائل على خدمة Google Firebase السحابية، وقد تكون خوادمها خارج مصر.',
    'Your privacy: this message is sent without any personal details; only the message text is stored, read by the church\'s authorized clergy and secretariat for follow-up only, and never shared with anyone else. Messages are stored on Google Firebase cloud servers, which may be outside Egypt.'
  ],
  'consentLabelAnon': ['أوافق على حفظ نص رسالتي ليطّلع عليه المسؤولون', 'I agree to my message text being stored and read by those responsible'],
  'errPhoneRequired': ['رقم الموبايل مطلوب لطلب الحجز', 'A mobile number is required for a booking request'],
  'errSubtype': ['اختر نوع المناسبة', 'Choose the occasion'],
  'errDate': ['اختر تاريخًا صحيحًا من اليوم فصاعدًا', 'Choose a valid date from today on'],
  'errWeddingDateForbidden': [
    'لا تُعقد الأكاليل والأفراح في هذا التاريخ ({reason})؛ يُرجى اختيار يوم آخر.',
    'Weddings are not held on this date ({reason}); please choose another day.',
  ],
  'errWeddingDateForbiddenGeneric': [
    'لا تُعقد الأكاليل والأفراح في أيام الأصوام أو الأربعاء والجمعة؛ يُرجى اختيار يوم آخر.',
    'Weddings are not held during fasts or on Wednesdays and Fridays; please choose another day.',
  ],
  'weddingDatePolicyNote': [
    'لا تُعقد الأكاليل والأفراح أيام الأربعاء والجمعة أو خلال فترات الأصوام (ما عدا أيام الخماسين المقدسة وعيدَي الميلاد والغطاس).',
    'Weddings are not held on Wednesdays, Fridays, or during Coptic fasting seasons (except during the Holy Fifty Days, Nativity, and Epiphany).',
  ],
  'errTime': ['اختر الوقت المفضل', 'Choose a preferred time'],
  'errTimePast': ['اختر وقتًا لاحقًا للوقت الحالي', 'Choose a time later than now'],
  'errDeceasedName': ['اسم المنتقل من ٢ إلى ٨٠ حرفًا', 'Deceased name must be 2–80 characters'],
  'labelAr': ['الاسم (عربي)', 'Name (Arabic)'],
  'labelEn': ['الاسم (إنجليزي)', 'Name (English)'],
  'opt_general': ['استفسار عام', 'General inquiry'],
  'opt_booking': ['حجز (مناسبة وتاريخ وموبايل)', 'Booking (occasion, date, mobile)'],
  'opt_complaint': ['شكوى', 'Complaint'],
  'opt_suggestion': ['اقتراح', 'Suggestion'],
  'opt_heading': ['عنوان', 'Heading'],
  'opt_paragraph': ['فقرة', 'Paragraph'],
  'opt_image': ['صورة (رابط)', 'Image (link)'],
  'opt_button': ['زر', 'Button'],
  'opt_link': ['رابط نصي', 'Text link'],
  'opt_donation': ['بيانات تبرع', 'Donation info'],
  'opt_heart': ['قلب', 'Heart'],
  'opt_book': ['كتاب', 'Book'],
  'opt_music': ['موسيقى', 'Music'],
  'opt_medical': ['طبي', 'Medical'],
  'opt_school': ['تعليم', 'School'],
  'opt_event': ['مناسبة', 'Event'],
  'opt_volunteer': ['خدمة', 'Volunteer'],
  'opt_donate': ['تبرع', 'Donate'],
  'opt_info': ['معلومات', 'Info'],
  'opt_star': ['نجمة', 'Star'],
  'opt_church': ['كنيسة', 'Church'],
  'opt_people': ['أشخاص', 'People'],
  'installAppTitle': ['تطبيق الكنيسة على هاتفك', 'Church app on your phone'],
  'installAppBody': ['تابع القداسات والصلوات والمواسم وتلقّ التنبيهات بسهولة من هاتفك.', 'Follow liturgies, prayers and seasons with easy updates on your phone.'],
  'installDownloadApk': ['تحميل التطبيق', 'Download app'],
  'versionLabel': ['إصدار {v}', 'v{v}'],
  'sizeMb': ['{mb} م.ب', '{mb} MB'],
  'installPwa': ['ثبّت التطبيق', 'Install app'],
  'installOlderPhone': ['هاتف قديم؟', 'Older phone?'],
  'installLater': ['لاحقًا', 'Later'],
  'installDismiss': ['إغلاق', 'Close'],
  'installOpenMethod': ['طريقة التثبيت', 'Install guide'],
  'installIosAction': ['طريقة الإضافة', 'How to add'],
  'installAppLink': ['حمّل التطبيق', 'Get the app'],
  'notifications': ['الإشعارات', 'Notifications'],
  'remindMe': ['ذكّرني', 'Remind me'],
  'remindMeSet': ['مجدول ({lead})', 'Set ({lead})'],
  'remindMePaused': ['محفوظ — الإشعارات متوقفة', 'Saved — notifications paused'],
  'remindMeSemantic': ['ذكّرني بـ {title}', 'Remind me about {title}'],
  'opt_announcements': ['إعلانات وتنبيهات الكنيسة', 'Church announcements & alerts'],
  'opt_verse_daily': ['آية اليوم الصباحية (خاص بالتطبيق)', 'Daily morning verse (app only)'],
  'opt_katameros_daily': ['قراءات وسنكسار اليوم (خاص بالتطبيق)', 'Daily Katameros & Synaxarium (app only)'],
  'opt_seasons': ['مواسم الكنيسة وبداية الأصوام', 'Church seasons & fasts'],
  'opt_feasts': ['أعياد ومناسبات الكنيسة (خاص بالتطبيق)', 'Church feasts & commemorations (app only)'],
  'opt_reminders': ['تذكيرات المناسبات والصلوات', 'Event & mass reminders'],
  'nm_tabNotifications': ['الإشعارات', 'Notifications'],
  'nm_tabInstall': ['تثبيت التطبيق', 'App install'],
};

/// Strings of deferred chunks (ADR-057: the notifications page, the reminder
/// sheet, the install guides): each chunk registers its own table before it
/// builds, so its text never weighs on `main.dart.js`.
final Map<String, List<String>> _chunkStrings = {};
final Set<Object> _registeredChunks = {};

/// Adds a deferred chunk's strings (idempotent per [table]).
void registerStrings(Map<String, List<String>> table) {
  if (_registeredChunks.add(table)) _chunkStrings.addAll(table);
}

/// Immutable deferred-translation message resolved at build time via
/// [BuildContext.tr] so locale toggles immediately re-render visible status
/// banners and chat notices without leaking deferred-chunk tables into
/// `main.dart.js` (ADR-185).
@immutable
class LocalizedMessage {
  final String key;
  final Map<String, String> args;
  final Map<String, Object> numericArgs;

  const LocalizedMessage(
    this.key, {
    this.args = const {},
    this.numericArgs = const {},
  });

  /// Resolves [key] in [context]'s active locale, localizing digits in
  /// [numericArgs] to Arabic-Indic digits when [BuildContext.isAr] is true.
  String resolve(BuildContext context) {
    if (args.isEmpty && numericArgs.isEmpty) return context.tr(key);
    final merged = <String, String>{...args};
    final ar = context.isAr;
    numericArgs.forEach((k, v) {
      final raw = '$v';
      merged[k] = ar ? toArabicDigits(raw) : raw;
    });
    return context.tr(key, merged);
  }
}

enum _DayCountForm { inDays, dayCount }

const Map<_DayCountForm, List<String>> _dayCountKeys = {
  // [en, two, few, many, zeroOrHundred]
  _DayCountForm.inDays: ['inDays', 'inTwoDays', 'inDays', 'inManyDays', 'inZeroOrHundredDays'],
  _DayCountForm.dayCount: ['dayCountMany', 'dayCountTwo', 'dayCountFew', 'dayCountMany', 'dayCountZeroOrHundred'],
};

extension L10nX on BuildContext {
  bool get isAr => Localizations.localeOf(this).languageCode == 'ar';

  /// Translated UI string; `{name}` placeholders replaced from [args].
  String tr(String key, [Map<String, String> args = const {}]) {
    final pair = _strings[key] ?? _chunkStrings[key];
    var s = pair == null ? key : (isAr ? pair[0] : pair[1]);
    args.forEach((k, v) => s = s.replaceAll('{$k}', v));
    return s;
  }

  String _formatDayCount(int n, _DayCountForm form) {
    final keys = _dayCountKeys[form]!;
    if (!isAr) return tr(keys[0], {'n': '$n'});
    if (n == 2) return tr(keys[1]);
    final mod100 = n % 100;
    final idx = mod100 >= 3 && mod100 <= 10 ? 2 : (mod100 >= 11 ? 3 : 4);
    return tr(keys[idx], {'n': toArabicDigits('$n')});
  }

  /// «بعد ٣ أيام» for a day [n] days ahead, with the Arabic count rules
  /// (ADR-054, ADR-208): 0 «اليوم», 1 «غدًا», 2 «بعد يومين», 3–10 «بعد ٣ أيام»,
  /// 11–99 «بعد ١١ يومًا», 100/101/102 «بعد ١٠٠ يوم», Arabic-Indic digits.
  /// English: "Today" / "Tomorrow" / "In {n} days".
  String inDays(int n) {
    if (n == 0) return tr('today');
    if (n == 1) return tr('tomorrow');
    return _formatDayCount(n, _DayCountForm.inDays);
  }

  /// «٠ يوم» / «يوم واحد» / «يومين» / «٥ أيام» / «١٢ يومًا» / «١٠٠ يوم»
  /// (Arabic count rules, ADR-054, ADR-208); "5 days".
  String dayCount(int n) {
    if (n == 1) return tr('dayCountOne');
    return _formatDayCount(n, _DayCountForm.dayCount);
  }

  /// Translated UI string, or null when [key] has no entry.
  String? trOrNull(String key) => (_strings.containsKey(key) || _chunkStrings.containsKey(key)) ? tr(key) : null;

  /// Picks the Arabic or English variant of a bilingual content field,
  /// trimming whitespace and falling back to whichever is non-empty.
  String pick(String ar, String en) => pickBilingual(ar, en, isAr: isAr);
}

/// Picks the Arabic or English variant of a bilingual content field, trimming
/// whitespace before checking emptiness and falling back to whichever variant
/// is non-empty.
String pickBilingual(String ar, String en, {required bool isAr}) {
  final a = ar.trim();
  final e = en.trim();
  if (isAr) return a.isNotEmpty ? a : e;
  return e.isNotEmpty ? e : a;
}
