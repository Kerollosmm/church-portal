import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/date_input.dart';
import '../domain/rules.dart' show toArabicDigits;
import 'date_localizations_cupertino_io.dart'
    if (dart.library.js_interop) 'date_localizations_cupertino_web.dart';

/// Eager application localization delegates scoped to Arabic (`ar`) and
/// English (`en`) without importing `package:intl` or `package:cupertino_ui`
/// into web `main.dart.js`.
///
/// Full `intl` date formatting for `showDatePicker` is activated inside
/// deferred routes (`/contact`, `/admin`) via `DeferredDateLocalizationsScope`.
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[
      AppMaterialLocalizationsDelegate(),
      AppWidgetsLocalizationsDelegate(),
      ...cupertinoLocalizationsDelegates,
    ];

bool _isSupportedAppLocale(Locale locale) =>
    locale.languageCode == 'ar' || locale.languageCode == 'en';

/// Provides zero-`intl` [MaterialLocalizations] for `ar` and `en` on the root
/// `MaterialApp`, covering eager Material tooltips, navigation labels,
/// clipboard actions, `showTimePicker`, and flexible Arabic date parsing.
class AppMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const AppMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isSupportedAppLocale(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return SynchronousFuture<MaterialLocalizations>(
      locale.languageCode == 'ar'
          ? const ArabicMaterialLocalizations()
          : const DefaultMaterialLocalizations(),
    );
  }

  @override
  bool shouldReload(covariant AppMaterialLocalizationsDelegate old) => false;
}

/// Lightweight pure-Dart Arabic (`ar`) [MaterialLocalizations] extending
/// [DefaultMaterialLocalizations] with zero `package:intl` dependency.
class ArabicMaterialLocalizations extends DefaultMaterialLocalizations {
  const ArabicMaterialLocalizations();

  static const List<String> _arWeekdays = <String>[
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  static const List<String> _arMonths = <String>[
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  static const List<String> _arNarrowWeekdays = <String>[
    'ح', 'ن', 'ث', 'ر', 'خ', 'ج', 'س',
  ];

  static String _twoDigitArabic(int number) =>
      toArabicDigits(number.toString().padLeft(2, '0'));

  @override ScriptCategory get scriptCategory => ScriptCategory.tall;
  @override String get backButtonTooltip => 'رجوع';
  @override String get closeButtonTooltip => 'إغلاق';
  @override String get closeButtonLabel => 'الإغلاق';
  @override String get openAppDrawerTooltip => 'فتح قائمة التنقل';
  @override String get drawerLabel => 'قائمة تنقل';
  @override String get showMenuTooltip => 'عرض القائمة';
  @override String get popupMenuLabel => 'قائمة منبثقة';
  @override String get menuBarMenuLabel => 'قائمة شريط القوائم';
  @override String get menuDismissLabel => 'إغلاق القائمة';
  @override String get moreButtonTooltip => 'المزيد';
  @override String get searchFieldLabel => 'بحث';
  @override String get clearButtonTooltip => 'محو النص';
  @override String get deleteButtonTooltip => 'حذف';
  @override String get copyButtonLabel => 'نسخ';
  @override String get pasteButtonLabel => 'لصق';
  @override String get cutButtonLabel => 'قص';
  @override String get selectAllButtonLabel => 'اختيار الكل';
  @override String get lookUpButtonLabel => 'بحث عام';
  @override String get searchWebButtonLabel => 'البحث على الويب';
  @override String get shareButtonLabel => 'مشاركة';
  @override String get scanTextButtonLabel => 'مسح النص ضوئيًا';
  @override String get okButtonLabel => 'حسنًا';
  @override String get cancelButtonLabel => 'الإلغاء';
  @override String get continueButtonLabel => 'المتابعة';
  @override String get saveButtonLabel => 'الحفظ';
  @override String get alertDialogLabel => 'تنبيه';
  @override String get dialogLabel => 'مربع حوار';
  @override String get bottomSheetLabel => 'بطاقة سفلية';
  @override String get modalBarrierDismissLabel => 'رفض';
  @override String get scrimLabel => 'تمويه';
  @override String scrimOnTapHint(String modalRouteContentName) => 'إغلاق "$modalRouteContentName"';
  @override String get refreshIndicatorSemanticLabel => 'إعادة تحميل';
  @override String get expandedHint => 'مصغَّر';
  @override String get collapsedHint => 'موسَّع';
  @override String get expandedIconTapHint => 'تصغير';
  @override String get collapsedIconTapHint => 'توسيع';
  @override String get expansionTileExpandedHint => 'يُرجى النقر مرّتين للتصغير.';
  @override String get expansionTileCollapsedHint => 'انقر مرّتين للتوسيع';
  @override String get expansionTileExpandedTapHint => 'تصغير';
  @override String get expansionTileCollapsedTapHint => 'وسِّع المربّع لعرض مزيد من التفاصيل.';
  @override String get reorderItemUp => 'نقل لأعلى';
  @override String get reorderItemDown => 'نقل لأسفل';
  @override String get reorderItemLeft => 'نقل لليمين';
  @override String get reorderItemRight => 'نقل لليسار';
  @override String get reorderItemToStart => 'نقل إلى بداية القائمة';
  @override String get reorderItemToEnd => 'نقل إلى نهاية القائمة';
  @override String get firstPageTooltip => 'الصفحة الأولى';
  @override String get lastPageTooltip => 'الصفحة الأخيرة';
  @override String get nextPageTooltip => 'الصفحة التالية';
  @override String get previousPageTooltip => 'الصفحة السابقة';
  @override String get nextMonthTooltip => 'الشهر التالي';
  @override String get previousMonthTooltip => 'الشهر السابق';
  @override String get rowsPerPageTitle => 'عدد الصفوف في الصفحة:';
  @override String aboutListTileTitle(String applicationName) => 'لمحة عن "$applicationName"';
  @override String get licensesPageTitle => 'التراخيص';
  @override String get viewLicensesButtonLabel => 'الاطّلاع على التراخيص';
  @override String get signedInLabel => 'تم تسجيل الدخول';
  @override String get hideAccountsLabel => 'إخفاء الحسابات';
  @override String get showAccountsLabel => 'إظهار الحسابات';
  @override String get anteMeridiemAbbreviation => 'ص';
  @override String get postMeridiemAbbreviation => 'م';
  @override String get timePickerDialHelpText => 'اختيار الوقت';
  @override String get timePickerInputHelpText => 'إدخال الوقت';
  @override String get timePickerHourLabel => 'ساعة';
  @override String get timePickerMinuteLabel => 'دقيقة';
  @override String get timePickerHourModeAnnouncement => 'اختيار الساعات';
  @override String get timePickerMinuteModeAnnouncement => 'اختيار الدقائق';
  @override String get invalidTimeLabel => 'يُرجى إدخال وقت صالح.';
  @override String get dialModeButtonLabel => 'التبديل إلى وضع "منتقي قُرص الساعة"';
  @override String get inputTimeModeButtonLabel => 'التبديل إلى وضع "إدخال النص"';
  @override String get currentDateLabel => 'تاريخ اليوم';
  @override String get selectedDateLabel => 'التاريخ المحدّد';
  @override String get unspecifiedDate => 'التاريخ';
  @override String get unspecifiedDateRange => 'النطاق الزمني';
  @override String get dateInputLabel => 'إدخال التاريخ';
  @override String get datePickerHelpText => 'اختيار التاريخ';
  @override String get dateHelpText => 'yyyy/mm/dd';
  @override String get invalidDateFormatLabel => 'التنسيق غير صالح.';
  @override String get dateOutOfRangeLabel => 'التاريخ خارج النطاق.';
  @override String get calendarModeButtonLabel => 'التبديل إلى التقويم';
  @override String get inputDateModeButtonLabel => 'التبديل إلى الإدخال';
  @override String get selectYearSemanticsLabel => 'اختيار العام';
  @override List<String> get narrowWeekdays => _arNarrowWeekdays;
  @override int get firstDayOfWeekIndex => 6;

  @override
  String tabLabel({required int tabIndex, required int tabCount}) {
    assert(tabIndex >= 1);
    assert(tabCount >= 1);
    return 'علامة التبويب ${formatDecimal(tabIndex)} من ${formatDecimal(tabCount)}';
  }

  @override
  String remainingTextFieldCharacterCount(int remaining) {
    if (remaining == 0) return 'لا أحرف متبقية';
    if (remaining == 1) return 'حرف واحد متبقٍ';
    final n = formatDecimal(remaining);
    if (remaining == 2) return 'حرفان ($n) متبقيان';
    final mod100 = remaining % 100;
    if (mod100 >= 3 && mod100 <= 10) return '$n أحرف متبقية';
    if (mod100 >= 11) return '$n حرفًا متبقيًا';
    return '$n حرف متبقٍ';
  }

  @override
  String formatDecimal(int number) =>
      toArabicDigits(super.formatDecimal(number)).replaceAll(',', '٬');

  @override
  String formatHour(TimeOfDay timeOfDay, {bool alwaysUse24HourFormat = false}) =>
      alwaysUse24HourFormat
          ? _twoDigitArabic(timeOfDay.hour)
          : formatDecimal(timeOfDay.hourOfPeriod == 0 ? 12 : timeOfDay.hourOfPeriod);

  @override
  String formatMinute(TimeOfDay timeOfDay) => _twoDigitArabic(timeOfDay.minute);

  @override
  String formatYear(DateTime date) => toArabicDigits(date.year.toString());

  @override
  String formatCompactDate(DateTime date) =>
      '${_twoDigitArabic(date.day)}/${_twoDigitArabic(date.month)}/${toArabicDigits(date.year.toString().padLeft(4, '0'))}';

  @override
  String formatShortDate(DateTime date) =>
      '${toArabicDigits('${date.day}')} ${_arMonths[date.month - 1]} ${formatYear(date)}';

  @override
  String formatMediumDate(DateTime date) =>
      '${_arWeekdays[date.weekday - 1]}، ${toArabicDigits('${date.day}')} ${_arMonths[date.month - 1]}';

  @override
  String formatFullDate(DateTime date) =>
      '${_arWeekdays[date.weekday - 1]}، ${toArabicDigits('${date.day}')} ${_arMonths[date.month - 1]} ${formatYear(date)}';

  @override
  String formatMonthYear(DateTime date) =>
      '${_arMonths[date.month - 1]} ${formatYear(date)}';

  @override
  String formatShortMonthDay(DateTime date) =>
      '${toArabicDigits('${date.day}')} ${_arMonths[date.month - 1]}';

  @override
  DateTime? parseCompactDate(String? inputString) =>
      parseArabicFlexibleDate(inputString);
}

/// Provides [WidgetsLocalizations] strictly for `ar` (RTL) and `en` (LTR)
/// without pulling `flutter_localizations`'s 80-locale widget translation table.
class AppWidgetsLocalizationsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const AppWidgetsLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isSupportedAppLocale(locale);

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return SynchronousFuture<WidgetsLocalizations>(
      locale.languageCode == 'ar'
          ? const ArabicWidgetsLocalizations()
          : const DefaultWidgetsLocalizations(),
    );
  }

  @override
  bool shouldReload(covariant AppWidgetsLocalizationsDelegate old) => false;
}

/// Arabic (`ar`) [WidgetsLocalizations] matching Flutter SDK translations while
/// inheriting any future defaults from [DefaultWidgetsLocalizations].
class ArabicWidgetsLocalizations extends DefaultWidgetsLocalizations {
  const ArabicWidgetsLocalizations();

  @override
  TextDirection get textDirection => TextDirection.rtl;

  @override
  String get copyButtonLabel => 'نسخ';

  @override
  String get cutButtonLabel => 'قص';

  @override
  String get lookUpButtonLabel => 'بحث عام';

  @override
  String get noResultsFound => 'لم يتم العثور على نتائج';

  @override
  String get pasteButtonLabel => 'لصق';

  @override
  String get radioButtonUnselectedLabel => 'غير محدّد';

  @override
  String get reorderItemDown => 'نقل لأسفل';

  @override
  String get reorderItemLeft => 'نقل لليمين';

  @override
  String get reorderItemRight => 'نقل لليسار';

  @override
  String get reorderItemToEnd => 'نقل إلى نهاية القائمة';

  @override
  String get reorderItemToStart => 'نقل إلى بداية القائمة';

  @override
  String get reorderItemUp => 'نقل لأعلى';

  @override
  String get searchResultsFound => 'تم العثور على نتائج بحث';

  @override
  String get searchWebButtonLabel => 'البحث على الويب';

  @override
  String get selectAllButtonLabel => 'اختيار الكل';

  @override
  String get shareButtonLabel => 'مشاركة';
}
