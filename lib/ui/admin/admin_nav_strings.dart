/// Admin-only localization strings for the mobile bottom navigation bar
/// and instant sidebar/drawer section search. Kept in a dedicated sibling
/// file so `admin_strings.dart` stays under CodeScene's line threshold and
/// zero admin strings leak into the public `/` bundle (Golden Rule 12).
const Map<String, List<String>> adminNavStrings = {
  'bottomNavOverview': ['نظرة عامة', 'Overview'],
  'bottomNavLiturgies': ['القداسات', 'Liturgies'],
  'bottomNavNotices': ['التنويهات', 'Notices'],
  'bottomNavMessages': ['الرسائل', 'Messages'],
  'navSearchHint': ['ابحث في الأقسام...', 'Search sections...'],
  'navSearchClear': ['مسح البحث', 'Clear search'],
  'navSearchEmpty': ['لا توجد أقسام مطابقة', 'No matching sections'],
  'navSearchReset': ['عرض كل الأقسام', 'Show all sections'],
};
