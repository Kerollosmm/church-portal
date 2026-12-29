import 'package:material_ui/material_ui.dart';

import '../domain/rules.dart' show toWesternDigits;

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
  'more': ['المزيد', 'More'],
  'language': ['English', 'العربية'],
  'learnMore': ['اعرف المزيد', 'Learn more'],
  'nextMass': ['القداس القادم', 'Next liturgy'],
  'nextPrayer': ['الصلاة القادمة', 'Next service'],
  'happeningNow': ['يُقام الآن', 'Happening now'],
  'untilTime': ['حتى {t}', 'Until {t}'],
  'validUntilPill': ['حتى {d}', 'Until {d}'],
  'notHeldToday': ['لا يُقام اليوم', 'Not held today'],
  'today': ['اليوم', 'Today'],
  'tomorrow': ['غدًا', 'Tomorrow'],
  'copticDate': ['التاريخ القبطي', 'Coptic date'],
  'eveOf': ['ليلة {d}', 'Eve of {d}'],
  'tonight': ['الليلة', 'Tonight'],
  'liveNow': ['بث مباشر الآن من الكنيسة', 'Live now from the church'],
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
  'programPdf': ['البرنامج / الكتيب', 'Programme / booklet'],
  'parallelAt': ['وفي نفس الوقت: {v}', 'At the same time: {v}'],
  'parallelThen': ['وبعدها {t}: {v}', 'Then at {t}: {v}'],
  'allCategories': ['الكل', 'All'],
  'readReadings': ['اقرأ القراءات', 'Read the readings'],
  'readSynaxarium': ['اقرأ السنكسار', 'Read Synaxarium'],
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
  'openInMaps': ['افتح في خرائط جوجل', 'Open in Google Maps'],
  'directions': ['الاتجاهات (GPS)', 'Directions (GPS)'],
  'location': ['موقع الكنيسة', 'Church location'],
  'mapTapToInteract': ['اضغط للتفاعل مع الخريطة', 'Click to interact with map'],
  'mapLockScroll': ['قفل الخريطة للتمرير', 'Lock map for scrolling'],
  'ourStory': ['قصتنا', 'Our story'],
  'directory': ['دليل الخدمات', 'Service directory'],
  'lastUpdated': ['آخر تحديث', 'Last updated'],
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
  'facebook': ['فيسبوك', 'Facebook'],
  'whatsapp': ['واتساب', 'WhatsApp'],
  'youtube': ['يوتيوب (البث المباشر)', 'YouTube (live)'],
  'whatsappChannel': ['قناة واتساب', 'WhatsApp channel'],
  'call': ['اتصال', 'Call'],
  'facilities': ['المرافق والخدمات', 'Facilities & services'],
  'phones': ['أرقام التليفون', 'Phone numbers'],
  'address': ['العنوان', 'Address'],
  'name': ['الاسم', 'Name'],
  'phone': ['رقم الموبايل', 'Mobile number'],
  'email': ['البريد الإلكتروني', 'Email'],
  'message': ['رسالتك', 'Your message'],
  'send': ['إرسال', 'Send'],
  'sending': ['جارٍ الإرسال…', 'Sending…'],
  'sent': ['تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.', 'Message sent. Thank you — we will get back to you soon.'],
  'sentAnonymous': [
    'تم إرسال رسالتك دون ذكر الاسم. شكرًا لك؛ لن نتمكن من الرد عليك لعدم حفظ بيانات تواصل.',
    'Your anonymous message has been sent. Thank you — no contact details were stored, so we cannot reply.',
  ],
  'contactQueuedFailed': [
    'تعذّر إرسال رسالتك المحفوظة عند عودة الاتصال — يُرجى مراجعتها والمحاولة مرة أخرى.',
    'Could not send your queued message when internet returned. You can review and resend it.'
  ],
  'offlineBanner': [
    'لا يوجد اتصال بالإنترنت — يتم عرض البيانات المحفوظة',
    'You are offline — showing saved data'
  ],
  'errEmail': ['بريد إلكتروني غير صحيح', 'Invalid email address'],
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
  'admin': ['لوحة التحكم', 'Admin'],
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
  'close': ['إغلاق', 'Close'],
  'enlargeImage': ['تكبير الصورة', 'Enlarge image'],
  'copy': ['نسخ', 'Copy'],
  'backTo': ['العودة إلى {s}', 'Back to {s}'],
  'details': ['التفاصيل', 'Details'],
  'itemUnavailable': ['هذه الصفحة غير متاحة حاليًا', 'This page is not available'],
  'addToCalendar': ['أضف إلى التقويم', 'Add to calendar'],
  'addToCalendarMenu': ['إضافة للتقويم', 'Add to calendar'],
  'addToCalendarUntil': ['أضف للتقويم (حتى {d})', 'Add to calendar (until {d})'],
  'cardActionsHint': ['اضغط مطولاً للإضافة للتقويم أو المشاركة', 'Long-press to add to calendar or share'],
  'share': ['مشاركة', 'Share'],
  'shareLink': ['مشاركة الرابط', 'Share link'],
  'shareWhatsapp': ['مشاركة على واتساب', 'Share on WhatsApp'],
  'linkCopied': ['تم نسخ الرابط', 'Link copied'],
  'linkCopyFailed': ['تعذّر نسخ الرابط: {u}', 'Could not copy the link: {u}'],
  'shareCancelledHint': ['لم تكتمل المشاركة', 'Share did not complete'],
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
  'footerSignature': ['كنيسة مكسيموس ودوماديوس والقوي الأنبا موسى الأسود - العصافرة 45',
      'Church of Sts Maximus & Domadius and the Strong Anba Moussa the Black – El-Asafra 45'],
  'dailyVerse': ['آية اليوم', 'Verse of the day'],
  'featuredPagesTitle': ['صفحات مميزة', 'Featured pages'],
  'categoryEmpty': ['لا توجد عناصر في هذا القسم بعد', 'Nothing in this section yet'],
  'copied': ['تم النسخ', 'Copied'],
  'bookingType': ['نوع المناسبة', 'Occasion'],
  'preferredDate': ['التاريخ المفضل', 'Preferred date'],
  'pickDate': ['اختر التاريخ', 'Pick a date'],
  'preferredTime': ['الوقت المفضل', 'Preferred time'],
  'deceasedName': ['اسم المنتقل', 'Deceased name'],
  'bookHall': ['حجز قاعة', 'Book hall'],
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
  'versionLabel': ['إصدار {v}', 'v{v}'],
  'sizeMb': ['{mb} م.ب', '{mb} MB'],
  'installOlderPhone': ['هاتف قديم؟', 'Older phone?'],
  'installDismiss': ['إغلاق', 'Close'],
  'installAppLink': ['حمّل التطبيق', 'Get the app'],
  'notifications': ['الإشعارات', 'Notifications'],
  'remindMe': ['ذكّرني', 'Remind me'],
  'remindMeSet': ['مجدول ({lead})', 'Set ({lead})'],
  'remindMePaused': ['محفوظ — الإشعارات متوقفة', 'Saved — notifications paused'],
  'opt_announcements': ['إعلانات وتنبيهات الكنيسة', 'Church announcements & alerts'],
  'opt_verse_daily': ['آية اليوم الصباحية (خاص بالتطبيق)', 'Daily morning verse (app only)'],
  'opt_katameros_daily': ['قراءات وسنكسار اليوم (خاص بالتطبيق)', 'Daily Katameros & Synaxarium (app only)'],
  'opt_seasons': ['مواسم الكنيسة وبداية الأصوام', 'Church seasons & fasts'],
  'opt_feasts': ['أعياد ومناسبات الكنيسة (خاص بالتطبيق)', 'Church feasts & commemorations (app only)'],
  'opt_reminders': ['تذكيرات المناسبات والصلوات', 'Event & mass reminders'],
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
    numericArgs.forEach((k, v) {
      merged[k] = toWesternDigits('$v');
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
    return tr(keys[idx], {'n': '$n'});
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
