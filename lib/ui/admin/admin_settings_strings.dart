/// Admin-only settings and media localization strings extracted from
/// `lib/core/l10n.dart` (Golden Rule 12) and kept in a dedicated file so
/// `admin_strings.dart` stays under CodeScene's declaration-line threshold.
const Map<String, List<String>> adminSettingsStrings = {
  'todayStagedLiveBanner': [
    'يوجد بث مُعلَّق من تجهيز الموسم سيُفعَّل عند بداية الموسم دون تغيير الإعدادات الحالية الآن. تعديل رابط البث أو وقت إيقافه هنا يُلغي الجزء المُعلَّق المقابل.',
    'A staged live stream from the season preparation will activate when the season starts, without changing the current settings now. Editing the stream link or its end time here cancels the matching staged part.',
  ],
  'todayStagedLiveRunningTitle': [
    'البث الموسمي مُفعَّل الآن',
    'Seasonal live stream is active now',
  ],
  'todayStagedLiveRunningUrlSet': [
    'رابط بث موسمي مُفعَّل',
    'Seasonal stream link active',
  ],
  'todayStagedLiveRunningEnds': [
    'ينتهي تلقائيًا: {t}',
    'Ends automatically: {t}',
  ],
  'todayStagedLiveRunningWarn': [
    'تعديل رابط البث أو وقت إيقافه هنا يُلغي البث الموسمي الجاري ويستبدله بإعداد يدوي.',
    'Editing the stream link or stop time here overrides the active seasonal broadcast with a manual setting.',
  ],
  'todayStagedLiveConfiguredTitle': [
    'إعدادات البث الموسمي مُطبَّقة (البث متوقف)',
    'Seasonal stream settings applied (broadcast off)',
  ],
  'todayStagedLiveConfiguredUrlSet': [
    'رابط بث موسمي مُعدّ',
    'Seasonal stream link configured',
  ],
  'todayStagedLiveConfiguredWarn': [
    'البث غير ظاهر للزوار لأن مفتاح البث متوقف أو انتهى وقته. تعديل رابط البث أو وقت إيقافه هنا يُلغي الإعداد الموسمي ويستبدله بإعداد يدوي.',
    'The stream is not live for visitors because the broadcast switch is off or its stop time has passed. Editing the stream link or stop time here overrides the seasonal setting with a manual one.',
  ],
  'todayStagedLiveDiffLabel': [
    'البث الموسمي المُعلَّق',
    'Staged seasonal live stream',
  ],
  'todayStagedLiveDiffUrl': [
    'رابط البث الموسمي',
    'Staged live-stream link',
  ],
  'todayStagedLiveDiffEnd': [
    'وقت إيقاف البث الموسمي',
    'Staged live-stream stop time',
  ],
  'todayStagedLiveDiffBoth': [
    'رابط البث الموسمي ووقت إيقافه',
    'Staged live-stream link and stop time',
  ],
  'todayStagedLiveDiffCleared': [
    'سيُمسح',
    'Cleared',
  ],
  'themeSrc_stagedPreset': [
    'من تجهيز الموسم الجاري',
    'from the running season preset',
  ],
  'role': ['الصلاحية', 'Role'],
  'password': ['كلمة المرور', 'Password'],
  'updatedBy': ['آخر تعديل {t} — {u}', 'Updated {t} — {u}'],
  'ok': ['موافق', 'OK'],
  'heroTitleAr': ['العنوان الرئيسي (عربي)', 'Hero title (Arabic)'],
  'heroTitleEn': ['العنوان الرئيسي (إنجليزي)', 'Hero title (English)'],
  'heroSubtitleAr': ['العنوان الفرعي (عربي)', 'Hero subtitle (Arabic)'],
  'heroSubtitleEn': ['العنوان الفرعي (إنجليزي)', 'Hero subtitle (English)'],
  'bannerAr': ['نص الإعلان (عربي)', 'Banner text (Arabic)'],
  'bannerEn': ['نص الإعلان (إنجليزي)', 'Banner text (English)'],
  'bannerLink': ['رابط الإعلان (اختياري)', 'Banner link (optional)'],
  'themeColors': ['تعديل ألوان ثيم', 'Edit a theme’s colours'],
  'dailyVerseText': ['نص الآية (بالعربية)', 'Verse text (Arabic)'],
  'dailyVerseRef': ['الشاهد (مثال: يوحنا 3: 16)', 'Reference (e.g. يوحنا 3: 16)'],
  'errorReporting': ['إرسال تقارير الأخطاء (Sentry)', 'Send error reports (Sentry)'],
  'heroShowAddress': ['إظهار العنوان في الواجهة', 'Show address in hero'],
  'heroMotion': ['حركة الواجهة والفيديو', 'Hero motion & video'],
  'heroSeasonTint': ['لون الموسم على صورة الواجهة', 'Season colour on the hero picture'],
  'labelAr': ['الاسم (عربي)', 'Name (Arabic)'],
  'labelEn': ['الاسم (إنجليزي)', 'Name (English)'],
  'imageTooLarge': ['الصورة كبيرة جدًا حتى بعد الضغط (الحد 700 ك.ب)', 'Image too large even after compression (limit 700 KB)'],
  'imageEmpty': ['ملف فارغ', 'Empty file'],
};
