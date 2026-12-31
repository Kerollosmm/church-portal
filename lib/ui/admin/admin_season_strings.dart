/// Admin-only Season Workspace, prayer programme, and guardrail localization
/// strings kept in a dedicated file (Golden Rule 12) so `admin_strings.dart`
/// stays comfortably under CodeScene's declaration-line threshold.
///
/// Season lifecycle behaviors covered by these strings:
/// - **Delete & 10-second Undo**: Soft-deleting or permanently deleting a
///   season atomically clears its owned site-wide `settings/features.seasonPreset`
///   (and restores legacy switches); tapping Undo restores both the season and
///   its preset.
/// - **Orphaned preset cleanup**: When `settings/features.seasonPreset` points
///   to a missing or soft-deleted season, admins see an orphan warning banner
///   with a one-tap «مسح التجهيز اليتيم» ("Clear orphaned preset") action, and
///   Visitor Preview honors the confirmed orphan status.
/// - **Revision revert sync**: Reverting a season revision clears or re-syncs
///   its site-wide preset dates/options to match the restored revision.
/// - **Season-type rekey (Keep old services)**: Choosing to keep old services
///   after changing a season's type leaves the old key's services untouched and
///   binds the editor's programme baseline/rollback to the new season key.
/// - **Search pause alignment**: Public site search hides regular weekly
///   liturgies while an active `replacesRegular` season (or `replaceRegular`
///   preset) is running, and hides meetings during Holy Week or an active
///   `hideMeetings` preset.
const Map<String, List<String>> adminSeasonStrings = {
  'selectSeasonType': ['اختر نوع الموسم', 'Select season type'],
  'seasonTypeRequired': ['يرجى اختيار نوع الموسم', 'Please select a season type'],
  'seasonReplaceGuardrailTitle': ['تنبيه قبل حفظ الموسم', 'Warning before saving season'],
  'seasonZeroPrayersBlockedTitle': [
    'لا يمكن استبدال الجدول بدون صلوات',
    'Cannot replace weekly schedule with 0 prayers',
  ],
  'seasonZeroPrayersBlockedBody': [
    'لا يمكن حفظ موسم يستبدل الجدول الأسبوعي العادي بدون صلوات موسمية ظاهرة؛ وإلا سيظهر جدول القداسات (/mass-schedule) فارغًا للزوار. أضف صلاة واحدة على الأقل أو استخدم أحد القوالب الجاهزة أولًا.',
    'Cannot save a season that replaces the regular weekly schedule with 0 visible seasonal prayers; otherwise the mass schedule (/mass-schedule) would appear empty to visitors. Add at least one seasonal prayer or use a liturgical template first.',
  ],
  'seasonZeroPrayersJumpProgram': ['الانتقال إلى برنامج الصلوات', 'Go to prayer programme'],
  'seasonZeroPrayersUnhide': ['إظهار الصلوات المخفية ({n})', 'Show hidden prayers ({n})'],
  'seasonZeroPrayersPresetBlocked': [
    'لا يمكن تطبيق هذا التجهيز لأنه يستبدل الجدول الأسبوعي ولا توجد صلوات موسمية ظاهرة مرتبطة بهذا الموسم؛ وإلا سيظهر جدول القداسات (/mass-schedule) فارغًا للزوار. أضف صلوات للموسم أولًا من «المواسم» أو أزِل علامة استبدال الجدول الأسبوعي.',
    'Cannot apply this preset because it replaces the weekly schedule while 0 visible seasonal prayers are linked; otherwise /mass-schedule would appear empty to visitors. Add seasonal prayers first in Seasons or untick "replace weekly schedule".',
  ],
  'seasonReplaceGuardrailConfirmBtn': ['حفظ رغم التنبيه', 'Save anyway'],
  'presetActiveTag': ['تجهيز مطبَّق', 'Preset active'],
  'presetStagedTag': ['تجهيز مجدول', 'Preset staged'],
  'presetExpiredTag': ['تجهيز منتهي', 'Preset expired'],
  'wsBehaviorTitle': ['سلوك ومظهر الموسم', 'Season behavior & appearance'],
  'wsBehaviorWindowNote': [
    'تُطبَّق الإعدادات المفعَّلة تلقائيًا طوال مدة الموسم وتعود للوضع العادي بعد انتهائه دون تدخل يدوي.',
    'Enabled rules apply automatically during the season dates and revert cleanly afterward with no manual cleanup.',
  ],
  'wsToggleReplace': ['صلوات الموسم تحل محل الجدول الأسبوعي', 'Season services replace the weekly schedule'],
  'wsToggleHideMeetings': ['إخفاء الاجتماعات', 'Hide regular meetings'],
  'wsToggleHideWedding': ['إخفاء حجز الأفراح', 'Hide wedding hall bookings'],
  'wsToggleCalmHero': ['واجهة هادئة بدون فيديو', 'Calm static hero (no video)'],
  'wsToggleTheme': ['تطبيق ثيم الموسم تلقائيًا', 'Auto-apply season theme'],
  'wsSwatchBg': ['الخلفية', 'Background'],
  'wsSwatchSurface': ['البطاقات', 'Surface'],
  'wsSwatchPrimary': ['الأساسي', 'Primary'],
  'wsSwatchAccent': ['التأكيد', 'Accent'],
  'wsNoTheme': ['هذا الموسم يستخدم ألوان الموقع المعتادة.', 'This season uses the site\'s default colours.'],
  'wsPdfUrlLabel': ['رابط ملف برنامج الموسم PDF (اختياري)', 'Season programme PDF link (optional)'],
  'wsLiveUrlLabel': ['رابط البث المباشر للموسم (اختياري)', 'Season live-stream URL (optional)'],
  'wsDraftOnlyNotice': [
    'هذا الموسم في وضع المسودة (غير مُفعَّل): إعدادات الموقع العامة (إخفاء الاجتماعات، إيقاف حجز الأفراح، تهدئة فيديو الواجهة، الثيم) ورابط البث المباشر معطَّلة مؤقتًا وتُفتح للتعديل فور تفعيل الموسم.',
    'This season is in draft mode (inactive): site-wide overrides (hiding meetings, disabling wedding bookings, calm static hero, theme) and the live-stream URL are disabled until you activate the season.',
  ],
  'wsPauseConfirmTitle': ['إيقاف تفعيل الموسم؟', 'Deactivate this season?'],
  'wsPauseConfirmBody': [
    'إيقاف تفعيل الموسم سيمسح إعدادات الموقع العامة (إخفاء الاجتماعات، إيقاف حجز الأفراح، تهدئة الواجهة، الثيم) ورابط البث المباشر المرتبطة به، وستحتاج لإعادة تفعيلها عند تشغيل الموسم مرة أخرى.',
    'Deactivating this season will clear its active/staged site-wide overrides (meetings, wedding bookings, calm hero, theme) and live-stream URL. You will need to configure them again when reactivating.',
  ],
  'wsPauseConfirmBtn': ['إيقاف ومسح الإعدادات', 'Deactivate & clear overrides'],
  'wsRestoreConfirmBody': [
    'سيتم إلغاء التجهيز المرتبط بهذا الموسم واسترجاع إعدادات الموقع وحقول الموسم السابقة كما كانت قبل تطبيقه.',
    'This will clear the preset owned by this season and restore the previous site-wide and preset-managed season fields.',
  ],
  'wsClearStagedPreset': [
    'مسح تجهيز الموسم المجدول',
    'Clear staged season behavior',
  ],
  'wsClearStagedPresetConfirmTitle': [
    'مسح تجهيز الموسم المجدول؟',
    'Clear staged season behavior?',
  ],
  'wsClearStagedPresetConfirmBody': [
    'سيتم مسح التجهيز المجدول المرتبط بهذا الموسم دون تعديل إعدادات الموقع الحالية، مع إرجاع حقول الموسم التي ضبطها التجهيز.',
    'This will clear the staged behavior for this season without changing current site-wide settings, and reset the season fields managed by the preset.',
  ],
  'wsOtherPresetWarn': [
    'يوجد تجهيز نشط لموسم آخر حاليًا؛ سيُحفظ هذا الموسم دون تغيير التجهيز النشط.',
    'Another season already has an active preset; this season will be saved without overwriting it.',
  ],
  'revertSeasonPresetClearNote': [
    'ملاحظة: سيتم أيضًا مسح تجهيز الموسم وإعدادات الموقع العامة المرتبطة به.',
    'Note: this will also clear this season\'s site-wide preset overrides.',
  ],
  'revertSeasonPresetSyncNote': [
    'ملاحظة: ستتم أيضًا مزامنة تجهيز الموسم ومواعيده مع القيم المستعادة.',
    'Note: this season\'s site-wide preset window and options will also sync to the reverted values.',
  ],
  'seasonDeletePresetConfirm': [
    'حذف الموسم «{n}» سيمسح أيضًا إعدادات الموقع العامة المرتبطة به (إخفاء الاجتماعات، إيقاف حجز الأفراح، تهدئة الواجهة، الثيم، ورابط البث المباشر) ويعيدها للوضع العادي. يمكنك التراجع خلال 10 ثوانٍ.',
    'Deleting "{n}" will also clear its active or staged site-wide overrides (meetings, wedding bookings, calm hero, theme, and live-stream URL) and restore normal settings. You can undo within 10 seconds.',
  ],
  'seasonBulkDeletePresetWarn': [
    'أحد المواسم المحددة يملك تجهيزًا نشطًا أو مجدولًا؛ سيتم مسح إعدادات الموقع العامة المرتبطة به (الاجتماعات، حجز الأفراح، تهدئة الواجهة، الثيم، والبث المباشر) وإعادتها للوضع العادي تلقائيًا.',
    'One of the selected seasons owns an active or staged preset; its site-wide overrides (meetings, wedding bookings, calm hero, theme, and live stream) will be cleared automatically.',
  ],
  'seasonPermanentDeletePresetWarn': [
    'هذا الموسم المحذوف ما زال يملك تجهيزًا مرتبطًا بإعدادات الموقع العامة؛ سيُمسح هذا التجهيز تلقائيًا عند الحذف النهائي.',
    'This trashed season still owns a site-wide preset; the preset will be cleared automatically upon permanent deletion.',
  ],
  'seasonOrphanBannerBody': [
    'توجد إعدادات موسمية عامة مرتبطة بموسم محذوف أو غير موجود؛ امسح التجهيز اليتيم لاستعادة الوضع العادي فورًا.',
    'Site-wide seasonal overrides still reference a deleted or missing season. Clear the orphaned preset to restore normal settings immediately.',
  ],
  'seasonOrphanClearBtn': [
    'مسح التجهيز اليتيم',
    'Clear orphaned preset',
  ],
  'seasonOrphanCleared': [
    'تم مسح التجهيز اليتيم واسترجاع الإعدادات العامة.',
    'Orphaned preset cleared and site-wide settings restored.',
  ],
  'wsScheduleEntry': ['صلوات وعظات الموسم ({n})', 'Seasonal prayers & sermons ({n})'],
  'wsManageSchedule': ['إدارة صلوات الموسم', 'Manage seasonal prayers'],
  'wsPreviewVisitor': ['معاينة تجربة الزائر', 'Preview as visitor'],
  'spTitle': ['برنامج صلوات الموسم', 'Seasonal prayer programme'],
  'spZeroGuardrail': ['لا توجد صلوات مضافة لهذا الموسم بعد — أضف صلاة أو استخدم قالب الموسم الجاهز قبل التفعيل.', 'No prayers are linked to this season yet — add a prayer or use a liturgical template before activating.'],
  'spHolyWeekBtn': ['إنشاء جدول أسبوع الآلام الجاهز', 'Generate Holy Week schedule'],
  'spKiahkBtn': ['توليد سهرات تسبحة كيهك', 'Generate Kiahk vigils'],
  'spJonahFastBtn': ['توليد جدول صوم يونان', 'Generate Jonah\'s Fast schedule'],
  'spMarianBtn': ['توليد جدول نهضة السيدة العذراء', 'Generate St. Mary\'s Revival schedule'],
  'spMoreTemplates': ['قوالب أخرى', 'Other templates'],
  'spNoKiahkWeekends': ['لا توجد عطلات سبت/أحد داخل فترة الموسم المحددة.', 'No Saturday–Sunday weekends fall within the selected season dates.'],
  'spRevivalBtn': ['توليد أيام النهضة تلقائياً', 'Auto-generate Revival days'],
  'spAddPrayer': ['إضافة صلاة', 'Add prayer'],
  'spApplyModeTitle': ['توجد صلوات حالية للموسم', 'Existing seasonal prayers found'],
  'spApplyModeBody': ['يوجد حاليًا {n} صلاة في برنامج الموسم. هل تريد الإضافة إليها أم استبدالها بالكامل؟', 'There are currently {n} prayers in this season. Append to them or replace them?'],
  'spAppend': ['إضافة إلى الصلوات الحالية', 'Append to existing prayers'],
  'spReplace': ['استبدال الصلوات الحالية', 'Replace existing prayers'],
  'spNeedDates': ['حدّد تاريخ بداية ونهاية الموسم أولًا لتوليد الأيام.', 'Set the season start and end dates first.'],
  'spInvalidRange': ['تاريخ النهاية يجب أن يكون بعد تاريخ البداية.', 'End date must be on or after start date.'],
  'spCappedNotice': ['تم توليد أول {max} يومًا فقط كحد أقصى للدفعة الواحدة.', 'Generated the first {max} days (batch cap).'],
  'spTitlePrefix': ['عنوان الصلاة الافتراضي', 'Default prayer title'],
  'spPrayerName': ['اسم الصلاة', 'Prayer title'],
  'spStart': ['من', 'From'],
  'spEnd': ['إلى', 'To'],
  'spPlace': ['المكان / الكنيسة', 'Place / Hall'],
  'spServiceType': ['نوع الخدمة', 'Service type'],
  'spType_vespers': ['عشية / نهضة', 'Vespers / Revival'],
  'spType_praise': ['تسبحة / بصخة', 'Praise / Pascha'],
  'spType_mass': ['قداس', 'Liturgy / Mass'],
  'spType_other': ['صلاة أخرى', 'Other'],
  'spSpeaker': ['الواعظ / الأب الكاهن', 'Speaker / Priest'],
  'spTopic': ['موضوع العظة', 'Sermon topic'],
  'spGenerate': ['توليد', 'Generate'],
  'spPickDate': ['اختر التاريخ', 'Pick date'],
  'spWeekday': ['أسبوعي ({d})', 'Weekly ({d})'],
  'spPrayerVisible': ['ظاهرة', 'Visible'],
  'spPrayerHidden': ['مخفية', 'Hidden'],
  'spToggleVisibleTip': ['إخفاء هذه الصلاة عن الزوار', 'Hide this prayer from visitors'],
  'spToggleHiddenTip': ['إظهار هذه الصلاة للزوار', 'Show this prayer to visitors'],
  'spCountWithHidden': ['{v} ظاهرة · {h} مخفية', '{v} visible · {h} hidden'],
  'spShareWhatsAppDisabledTip': [
    'أضف صلاة ظاهرة واحدة على الأقل لتفعيل المشاركة على واتساب.',
    'Add or show at least one visible prayer to enable WhatsApp sharing.',
  ],
  'spRevivalErrStart': ['أدخل وقت بداية صحيح مثل 18:30.', 'Enter a valid start time such as 18:30.'],
  'spRevivalErrEnd': [
    'أدخل وقت نهاية صحيح ومختلف عن وقت البداية (أو اتركه فارغًا).',
    'Enter a valid end time different from start time (or leave blank).',
  ],
  'spErrTitle': ['أدخل اسم الصلاة في الصف {row}.', 'Enter a prayer title in row {row}.'],
  'spErrDate': ['حدّد التاريخ في الصف {row}.', 'Pick a date in row {row}.'],
  'spErrStart': ['أدخل وقت البداية بشكل صحيح في الصف {row}.', 'Enter a valid start time in row {row}.'],
  'spErrEnd': ['أدخل وقت نهاية صحيح ومختلف عن البداية في الصف {row}.', 'Enter a valid end time different from start in row {row}.'],
};
