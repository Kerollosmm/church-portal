/// Admin-only localization strings for unified effective visibility badges,
/// toggle snackbars, editor parent-visibility warnings, alert section-off
/// notices, and features seasonal override indicators. Kept in a dedicated
/// sibling file so `admin_strings.dart` stays under CodeScene's line threshold.
const Map<String, List<String>> adminVisibilityStrings = {
  // List status badges
  'hiddenBySectionTag': ['القسم متوقف', 'Section off'],
  'hiddenBySeasonTag': ['موقوف بالموسم', 'Paused by season'],
  'hiddenByCategoryTag': ['القسم الأب مخفي', 'Parent hidden'],
  // Contextual visibility toggle snackbars (when item visible -> true, but not live)
  'nowVisibleHiddenBySection': [
    'تم حفظ إظهار العنصر، لكنه ما زال مخفيًا عن الزوار لأن القسم متوقف في إعدادات الموقع',
    'Saved as visible, but visitors still cannot see it because its section is off in site settings',
  ],
  'nowVisibleHiddenBySeason': [
    'تم حفظ إظهار العنصر، لكنه مخفي مؤقتًا عن الزوار بسبب تجهيز الموسم الجاري',
    'Saved as visible, but temporarily hidden from visitors by the active season preset',
  ],
  'nowVisibleHiddenByCategory': [
    'تم حفظ إظهار العنصر، لكنه ما زال مخفيًا عن الزوار لأن القسم الأب مخفي',
    'Saved as visible, but visitors still cannot see it because its parent category is hidden',
  ],
  'nowVisibleInactiveAlert': [
    'تم حفظ إظهار التنبيه، لكنه موقوف حاليًا — فعّل «نشط» ليظهر للزوار',
    'Saved as visible, but the alert is inactive — enable Active for visitors to see it',
  ],
  'nowVisibleInactiveSeason': [
    'تم حفظ إظهار الموسم، لكنه موقوف حاليًا — فعّل «نشط» ليظهر للزوار',
    'Saved as visible, but the season is inactive — enable Active for visitors to see it',
  ],
  'nowVisibleScheduled': [
    'تم حفظ إظهار العنصر، وسيظهر للزوار تلقائيًا عند حلول موعد بدايته',
    'Saved as visible — it will appear to visitors automatically when its start time arrives',
  ],
  'nowVisibleExpired': [
    'تم حفظ إظهار العنصر، لكن مدته انتهت فلن يظهر للزوار حتى يتم تحديث تاريخه',
    'Saved as visible, but its end date has passed so visitors will not see it until updated',
  ],
  // Document editor non-blocking parent-visibility warnings
  'editorParentHiddenBySection': [
    'هذا القسم متوقف حاليًا في «أقسام الموقع». يمكنك الحفظ الآن، لكن لن يظهر هذا العنصر للزوار حتى يتم تفعيل القسم.',
    'This section is currently turned off in Site Sections. You can still save, but visitors will not see this item until the section is enabled.',
  ],
  'editorParentHiddenBySeason': [
    'هذا القسم مخفي مؤقتًا عن الزوار بسبب تجهيز الموسم الجاري. يمكنك الحفظ الآن، وسيعود للظهور تلقائيًا بعد انتهاء الموسم.',
    'This section is temporarily hidden from visitors by the active season preset. You can still save, and it will reappear automatically when the season ends.',
  ],
  'editorParentHiddenByCategory': [
    'القسم الأب المختار مخفي حاليًا. يمكنك الحفظ الآن، لكن لن يظهر هذا العنصر للزوار حتى يتم إظهار القسم الأب.',
    'The selected parent category is currently hidden. You can still save, but visitors will not see this item until the parent category is shown.',
  ],
  // Alert publish status notice when Sections.alerts is off
  'alertPublishSectionOffTag': ['قسم التنبيهات متوقف', 'Alerts section off'],
  'alertPublishSectionOffDetail': [
    'قسم التنبيهات العاجلة متوقف في إعدادات الموقع — لن يرى الزوار هذا التنبيه حتى يتم تفعيل القسم.',
    'The Urgent Alerts section is disabled in site settings — visitors will not see this alert until the section is enabled.',
  ],
  // Features editor active season preset override indicator
  'sectionPausedBySeasonBadge': ['مخفي مؤقتًا بالموسم', 'Paused by season'],
  'sectionPausedBySeasonHint': [
    'تجهيز الموسم الجاري يُخفي هذا القسم مؤقتًا عن الزوار. المفتاح أعلاه يعرض الإعداد الأساسي المحفوظ ولن يتغير عند حفظ إعدادات أخرى.',
    'The active season preset is temporarily hiding this section from visitors. The switch above reflects your saved baseline setting and is preserved when saving other settings.',
  ],
  // Non-owner guards on custom pages containing donation blocks
  'donationPageOwnerLockBanner': [
    'تحتوي هذه الصفحة على فقرة تبرعات؛ تعديل محتوى الصفحة أو رابطها أو إظهارها أو حذفها متاح لمالك البوابة فقط.',
    'This page contains a donation block. Only the portal owner can edit its content, slug, visibility, or delete it.',
  ],
  'donationPageOwnerOnlyTooltip': [
    'تغيير ظهور أو حذف صفحة تحتوي على فقرة تبرعات متاح لمالك البوابة فقط',
    'Only the portal owner can change visibility or delete a page with a donation block',
  ],
  'duplicateDroppedDonationBlocks': [
    'تم استبعاد فقرات التبرعات من النسخة المكررة لأن إنشاء صفحات بفقرات تبرعات متاح لمالك البوابة فقط.',
    'Donation blocks were omitted from the duplicate because only the portal owner can create pages with donation blocks.',
  ],
};
