/// Admin-only localization strings for WhatsApp share sheets and Inbox reply
/// launches. Kept in a dedicated sibling file so `admin_strings.dart` stays
/// under CodeScene's declaration-line threshold and zero admin strings leak into
/// `main.dart.js`.
const Map<String, List<String>> adminWhatsAppStrings = {
  'copyWhatsApp': ['مشاركة على واتساب', 'Share on WhatsApp'],
  'copiedWhatsApp': ['تم نسخ رسالة الواتساب', 'WhatsApp message copied'],
  'copyWhatsAppFailed': ['تعذر النسخ التلقائي — انسخ النص يدوياً', 'Could not copy automatically — copy manually'],
  'spShareWhatsApp': ['مشاركة على واتساب', 'Share on WhatsApp'],
  'waShareTitle': ['مشاركة رسالة واتساب', 'Share on WhatsApp'],
  'waOpenInWhatsApp': ['فتح في واتساب', 'Open in WhatsApp'],
  'waCopyText': ['نسخ النص', 'Copy text'],
  'waLangAr': ['عربي', 'Arabic'],
  'waLangEn': ['English', 'English'],
  'waScopeAll': ['البرنامج بالكامل', 'Full schedule'],
  'waScopeToday': ['اليوم', 'Today'],
  'waScopeNext3': ['3 أيام', 'Next 3 days'],
  'waScopeNext7': ['7 أيام', 'Next 7 days'],
  'waPreviewLabel': ['نص الرسالة (يمكنك التعديل قبل الإرسال)', 'Message preview (editable)'],
  'waLengthWarning': [
    'الرسالة طويلة لفتحها مباشرة في واتساب (تتجاوز الحد الآمن للرابط). انسخ النص بالكامل أو اختر مدة أقصر حتى لا ينقص شيء.',
    'Message exceeds the safe WhatsApp link length. Copy the full text or narrow the day range so nothing is truncated.',
  ],
  'waLengthWarningSingle': [
    'الرسالة طويلة لفتحها مباشرة في واتساب (تتجاوز الحد الآمن للرابط). استخدم «نسخ النص» لإرسالها كاملة دون نقص.',
    'Message exceeds the safe WhatsApp link length. Use "Copy text" to send it in full without truncation.',
  ],
  'waFallbackCopied': [
    'تم نسخ النص بالكامل لأن الرسالة تتجاوز حد رابط واتساب — الصقها في واتساب مباشرة',
    'Full text copied (exceeded WhatsApp link length) — paste directly in WhatsApp',
  ],
  'replyViaWhatsapp': ['رد عبر واتساب', 'Reply via WhatsApp'],
  'waLaunchBlockedCopied': [
    'تعذر فتح واتساب تلقائيًا — تم نسخ الرسالة بالكامل، الصقها في واتساب مباشرة.',
    'Could not open WhatsApp automatically — full message copied, paste it directly in WhatsApp.',
  ],
  'waLaunchBlockedCopyFailed': [
    'تعذر فتح واتساب والنسخ التلقائي — حدّد النص أدناه وانسخه يدويًا.',
    'Could not open WhatsApp or copy automatically — select and copy the text below manually.',
  ],
  'waReplyLaunchCopyFailed': [
    'تعذر فتح واتساب والنسخ التلقائي — يرجى المحاولة مرة أخرى.',
    'Could not open WhatsApp or copy the reply automatically — please try again.',
  ],
  'waReplyWebCopied': [
    'تم نسخ نص الرد احتياطيًا؛ إذا لم يفتح واتساب يمكنك لصقه مباشرة.',
    'Reply text copied to clipboard — if WhatsApp did not open, paste it directly.',
  ],
  'waReplyWebCopyFailed': [
    'تعذّر النسخ التلقائي — إذا لم يفتح واتساب يرجى المحاولة مرة أخرى.',
    'Could not copy automatically — if WhatsApp did not open, please try again.',
  ],
  'waWebLaunchedCopied': [
    'تم فتح واتساب — ونسخنا الرسالة احتياطيًا لو حجب المتصفح النافذة، يمكنك لصقها مباشرة.',
    'Opening WhatsApp — message also copied to clipboard in case your browser blocked the popup.',
  ],
  'waWebLaunchedCopyFailed': [
    'تم فتح واتساب — لو حجب المتصفح النافذة، حدّد النص أدناه وانسخه يدويًا.',
    'Opening WhatsApp — if your browser blocked the popup, select and copy the text below manually.',
  ],
  'waOverwriteConfirmText': [
    'لديك تعديلات يدوية على نص الرسالة — هل تريد استبدالها بالقالب الجديد؟',
    'You have manual edits in the message — replace them with the newly generated template?',
  ],
  'waOverwriteApply': ['استبدال التعديلات', 'Replace edits'],
  'waOverwriteCancel': ['الاحتفاظ بتعديلاتي', 'Keep my edits'],
  'waWarnUnsaved': [
    'التعديلات غير محفوظة بعد — احفظ التغييرات أولًا ليظهر التحديث للزوار على الموقع.',
    'Unsaved changes — save first so visitors see the update on the site.',
  ],
  'waWarnHiddenOrInactive': [
    'هذا العنصر مخفي أو غير مفعّل حاليًا — لن يظهر للزوار على الموقع حتى تفعّله.',
    'This item is currently hidden or inactive — visitors will not see it on the site until enabled.',
  ],
  'waWarnExpired': [
    'انتهى وقت هذا العنصر بتوقيت القاهرة — لن يظهر للزوار على الموقع.',
    'This item has already expired (Cairo time) — it is no longer shown to visitors.',
  ],
  'waWarnInvalidSlug': [
    'رابط الصفحة أو القسم غير صالح بعد — اكتب رابطًا بحروف إنجليزية صغيرة وأرقام وشرطات فقط (مثل: easter-program) واحفظه أولًا.',
    'This page or section link is not valid yet — use lowercase English letters, digits, and hyphens only (e.g. easter-program) and save first.',
  ],
  'waWarnScheduled': [
    'هذه الصفحة مجدولة لموعد لاحق بتوقيت القاهرة — لن تظهر للزوار حتى يحين موعد بدايتها.',
    'This page is scheduled for a future time (Cairo time) — visitors will not see it until its start time.',
  ],
  'waWarnEmptySection': [
    'هذا القسم فارغ حاليًا ولا يحتوي على عناصر ظاهرة — أضف عنصرًا أو صفحة ظاهرة بداخله حتى يفتح للزوار.',
    'This section is currently empty with no visible items — add a visible item or page before sharing it with visitors.',
  ],
  'waWarnDisabledRoute': [
    'الرابط يشير إلى قسم متوقف حاليًا في الإعدادات — لن يعمل مع الزوار حتى يُفعّل.',
    'The link points to a section that is currently disabled — visitors cannot open it until enabled.',
  ],
  'waWarnPushNotSent': [
    'هذا الإشعار لم يكتمل إرساله (ملغي أو منتهي أو به خطأ) — راجع نصه قبل المشاركة على واتساب.',
    'This push notice did not complete sending (cancelled, failed, or expired) — review it before sharing on WhatsApp.',
  ],
  'waWindowEmpty': [
    'لا توجد صلوات ظاهرة في هذه الفترة.',
    'No visible prayers in this date range.',
  ],
};
