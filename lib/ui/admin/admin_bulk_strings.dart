/// Admin-only localization strings for bulk selection mode (`CollectionListScreen`
/// and `MessagesScreen`), including bulk booking status actions. Kept in a
/// dedicated sibling file so `admin_strings.dart` stays under CodeScene's
/// declaration-line threshold.
const Map<String, List<String>> adminBulkStrings = {
  'selectItems': ['تحديد', 'Select'],
  'selectAll': ['تحديد الكل', 'Select all'],
  'deselectAll': ['إلغاء تحديد الكل', 'Deselect all'],
  'selectedCount': ['{n} محدد', '{n} selected'],
  'selectItemLabel': ['تحديد {n}', 'Select {n}'],
  'bulkShow': ['إظهار', 'Show'],
  'bulkHide': ['إخفاء', 'Hide'],
  'bulkConfirm': ['تأكيد', 'Confirm'],
  'bulkShown': ['تم إظهار {n} عناصر', 'Shown {n} item(s)'],
  'bulkHidden': ['تم إخفاء {n} عناصر', 'Hidden {n} item(s)'],
  'bulkConfirmed': ['تم تأكيد {n} عناصر', 'Confirmed {n} item(s)'],
  'bulkHandled': ['تمت متابعة {n} رسائل', 'Marked {n} message(s) handled'],
  'bulkHandledSkipped': ['تمت متابعة {n} رسائل (تم تخطي {s})', 'Marked {n} message(s) handled ({s} skipped)'],
  'bulkBookingStatusTitle': ['تغيير حالة الحجز', 'Change booking status'],
  'bulkBookingStatusUpdated': ['تم تحديث {n} حجز إلى «{status}»', 'Updated {n} booking(s) to {status}'],
  'bulkBookingStatusUpdatedSkipped': [
    'تم تحديث {n} حجز إلى «{status}» (تم تخطي {s})',
    'Updated {n} booking(s) to {status} ({s} skipped)',
  ],
  'bulkBookingStatusNoChanges': ['لم يتم تحديث أي حجز (تم تخطي {s})', 'No bookings updated ({s} skipped)'],
  'deleteSelectedConfirm': [
    'نقل {n} عناصر إلى المحذوفات مؤخرًا؟ يمكنك استرجاعها خلال 30 يومًا.',
    'Move {n} item(s) to Recently Deleted? You can restore them for 30 days.',
  ],
  'deleteSelectedCatsConfirm': [
    'حذف {n} أقسام؟ ستُخفى عناصرها ({c}) من الموقع ولن تُحذف، وتظهر تحت «عناصر بدون قسم».',
    'Delete {n} section(s)? Their {c} item(s) are hidden from the site, never deleted, and stay under "Unassigned items".',
  ],
  'deleteSelectedMessagesConfirm': [
    'نقل {n} رسائل إلى المحذوفات مؤخرًا؟ يمكنك استرجاعها خلال 30 يومًا.',
    'Move {n} message(s) to Recently Deleted? You can restore them for 30 days.',
  ],
};
