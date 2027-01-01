/// Admin-only localization strings for the denied-access gate's account code
/// copy action and plain-language servant onboarding hint. Kept in a sibling
/// file so `admin_strings.dart` stays under CodeScene's line threshold and
/// zero admin strings leak into the public `/` bundle (Golden Rule 12).
const Map<String, List<String>> adminGateStrings = {
  'copyMyAccountCode': ['نسخ كود حسابي', 'Copy my account code'],
  'copiedAccountCode': ['تم نسخ كود حسابك', 'Account code copied'],
  'copyAccountCodeFailed': [
    'تعذّر النسخ تلقائيًا؛ يمكنك تحديد الكود ونسخه يدويًا:',
    'Could not copy automatically; you can select and copy the code manually:',
  ],
  'notAdminCodeHint': [
    'أرسل هذا الكود إلى مالك لوحة التحكم في الكنيسة لتفعيل صلاحياتك.',
    'Send this code to the church admin owner to activate your permissions.',
  ],
};
