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
  'imageUploaded': ['صورة مرفوعة', 'Uploaded image'],
  // Plain localized admin error guidance (no bracketed English codes or raw exception leaks)
  'adminErrDeadlineExceeded': [
    'انتهت مهلة الاتصال بالخادم — تأكد من الإنترنت وحاول مرة أخرى',
    'The request timed out — check your internet connection and try again',
  ],
  'adminErrNotFound': [
    'العنصر المطلوب غير موجود أو تم حذفه',
    'The requested item was not found or was deleted',
  ],
  'adminErrResourceExhausted': [
    'تم الوصول للحد المسموح مؤقتًا — حاول مرة أخرى بعد قليل',
    'Temporarily reached the usage limit — please try again shortly',
  ],
  'adminErrFailedPrecondition': [
    'لا يمكن إتمام العملية في الحالة الحالية — حدّث الصفحة وحاول مرة أخرى',
    'This action cannot be completed right now — refresh and try again',
  ],
  'adminErrAborted': [
    'تعارض في التعديل — حدّث الصفحة وحاول مرة أخرى',
    'Save conflict — please refresh and try again',
  ],
  'adminErrCancelled': [
    'تم إلغاء العملية',
    'The action was cancelled',
  ],
  'adminErrGeneric': [
    'حدث خطأ غير متوقع — حاول مرة أخرى بعد قليل',
    'An unexpected error occurred — please try again shortly',
  ],
  // Targeted undo, admin expiry confirmation, and category trash restore notices
  'imageRemovedUndo': ['تمت إزالة الصورة', 'Image removed'],
  'galleryPhotoRemovedUndo': ['تمت إزالة الصورة من المعرض', 'Photo removed from gallery'],
  'faqRemovedUndo': ['تم حذف السؤال', 'Question removed'],
  'spPrayerRemovedUndo': ['تم حذف الصلاة من البرنامج', 'Prayer removed from schedule'],
  'confirmClearAdminExpiry': [
    'إزالة تاريخ انتهاء صلاحية هذا المشرف؟ ستصبح صلاحيته دائمة حتى يتم إيقافها أو إزالتها يدويًا.',
    'Clear this admin\'s expiry date? Their access will remain permanent until manually paused or removed.',
  ],
  'catRestoredWithPages': [
    'تمت استعادة القسم وإعادة ربط {p} صفحة',
    'Restored section and re-attached {p} page(s)',
  ],
  'catRestoredWithItemsAndPages': [
    'تمت استعادة القسم وإظهار {n} عنصر وإعادة ربط {p} صفحة',
    'Restored section, showed {n} item(s), and re-attached {p} page(s)',
  ],
  'catRestoredChildrenFailed': [
    'تمت استعادة القسم، لكن تعذّر استعادة بعض العناصر أو الصفحات: {e}',
    'Section restored, but some items or pages could not be restored: {e}',
  ],
  'catRetryRecovery': [
    'استكمال الاستعادة',
    'Retry recovery',
  ],
  'catRestoredPagesNotice': [
    'تمت استعادة القسم. أي صفحات قسم فُصلت عند الحذف لا يُعاد ربطها تلقائيًا ويمكنك إعادة ربطها يدويًا إذا لزم الأمر.',
    'Section restored. Any section pages detached during deletion are not re-attached automatically and can be re-attached manually if needed.',
  ],
  'catRestoredWithItemsAndPagesNotice': [
    'تمت استعادة القسم وإظهار {n} عنصر. أي صفحات قسم فُصلت عند الحذف لا يُعاد ربطها تلقائيًا ويمكنك إعادة ربطها يدويًا إذا لزم الأمر.',
    'Restored section and showed {n} item(s). Any section pages detached during deletion are not re-attached automatically and can be re-attached manually if needed.',
  ],
  // Assistant FAQ live combined budget meter & 1-tap Arabic starter templates
  'assistantBudgetLabel': [
    'المساحة المشتركة للأسئلة وأسلوب الرد',
    'Shared FAQ & response style budget',
  ],
  'assistantBudgetCount': ['{count} حرف', '{count} chars'],
  'assistantBudgetApproaching': [
    'اقتربت من الحد الأقصى — اختصر الإجابات قليلًا لتجنب تعذّر الحفظ.',
    'Approaching the limit — keep answers concise to avoid save errors.',
  ],
  'assistantBudgetOver': [
    'تجاوزت الحد المسموح بـ {n} حرف — اختصر بعض الإجابات أو تعليمات أسلوب الرد قبل الحفظ.',
    'Over the limit by {n} characters — trim some answers or style instructions before saving.',
  ],
  'assistantFaqEmptyTitle': [
    'لا توجد أسئلة شائعة بعد',
    'No FAQs added yet',
  ],
  'assistantFaqEmptyHint': [
    'أضف أسئلة يكررها الزوار مع إجابات مختصرة، أو ابدأ بقالب جاهز وعدّله حسب كنيستك.',
    'Add common visitor questions with concise answers, or start from a template and tailor it to your parish.',
  ],
  'assistantFaqStartersLabel': [
    'قوالب جاهزة للإضافة بضغطة واحدة:',
    'One-tap starter templates:',
  ],
  'dailyVerseDisabledHint': [
    'آية اليوم مخفية حاليًا من الصفحة الرئيسية — فعّل المفتاح لاختيار التدوير اليومي أو آية ثابتة.',
    'Verse of the day is currently hidden on the home page — turn the switch on to choose daily rotation or a fixed verse.',
  ],
  'footerPhonesSectionOff': [
    'قسم «التليفونات والعنوان والخريطة» موقوف — لن تظهر الأرقام في التذييل حتى يُفعَّل.',
    'The "Phones, address & map" section is off — phone numbers will not appear in the footer until it is enabled.',
  ],
  'footerSocialsSectionOff': [
    'قسم «روابط التواصل الاجتماعي» موقوف — لن تظهر الروابط في التذييل حتى يُفعَّل.',
    'The "Social links" section is off — social links will not appear in the footer until it is enabled.',
  ],
  'heroShowAddressOverridden': [
    'يوجد عنوان فرعي مخصّص للواجهة — يظهر مكان عنوان الكنيسة في الصفحة الرئيسية حتى يُمسح.',
    'A custom hero subtitle is set — it replaces the church address on the home page until cleared.',
  ],
};
