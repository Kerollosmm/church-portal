import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/date_input.dart';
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

  @override
  ScriptCategory get scriptCategory => ScriptCategory.tall;

  @override
  String get backButtonTooltip => 'رجوع';

  @override
  String get closeButtonTooltip => 'إغلاق';

  @override
  String get closeButtonLabel => 'الإغلاق';

  @override
  String get openAppDrawerTooltip => 'فتح قائمة التنقل';

  @override
  String get drawerLabel => 'قائمة تنقل';

  @override
  String get showMenuTooltip => 'عرض القائمة';

  @override
  String get popupMenuLabel => 'قائمة منبثقة';

  @override
  String get menuBarMenuLabel => 'قائمة شريط القوائم';

  @override
  String get menuDismissLabel => 'إغلاق القائمة';

  @override
  String get moreButtonTooltip => 'المزيد';

  @override
  String get searchFieldLabel => 'بحث';

  @override
  String get clearButtonTooltip => 'محو النص';

  @override
  String get deleteButtonTooltip => 'حذف';

  @override
  String get copyButtonLabel => 'نسخ';

  @override
  String get pasteButtonLabel => 'لصق';

  @override
  String get cutButtonLabel => 'قص';

  @override
  String get selectAllButtonLabel => 'اختيار الكل';

  @override
  String get lookUpButtonLabel => 'بحث عام';

  @override
  String get searchWebButtonLabel => 'البحث على الويب';

  @override
  String get shareButtonLabel => 'مشاركة';

  @override
  String get okButtonLabel => 'حسنًا';

  @override
  String get cancelButtonLabel => 'الإلغاء';

  @override
  String get continueButtonLabel => 'المتابعة';

  @override
  String get saveButtonLabel => 'الحفظ';

  @override
  String get alertDialogLabel => 'تنبيه';

  @override
  String get dialogLabel => 'مربع حوار';

  @override
  String get bottomSheetLabel => 'بطاقة سفلية';

  @override
  String get modalBarrierDismissLabel => 'رفض';

  @override
  String get scrimLabel => 'تمويه';

  @override
  String get refreshIndicatorSemanticLabel => 'إعادة تحميل';

  @override
  String get anteMeridiemAbbreviation => 'ص';

  @override
  String get postMeridiemAbbreviation => 'م';

  @override
  String get timePickerDialHelpText => 'اختيار الوقت';

  @override
  String get timePickerInputHelpText => 'إدخال الوقت';

  @override
  String get timePickerHourLabel => 'ساعة';

  @override
  String get timePickerMinuteLabel => 'دقيقة';

  @override
  String get timePickerHourModeAnnouncement => 'اختيار الساعات';

  @override
  String get timePickerMinuteModeAnnouncement => 'اختيار الدقائق';

  @override
  String get invalidTimeLabel => 'يُرجى إدخال وقت صالح.';

  @override
  String get dialModeButtonLabel => 'التبديل إلى وضع "منتقي قُرص الساعة"';

  @override
  String get inputTimeModeButtonLabel => 'التبديل إلى وضع "إدخال النص"';

  @override
  String formatCompactDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year.toString().padLeft(4, '0');
    return '$day/$month/$year';
  }

  @override
  String formatFullDate(DateTime date) =>
      '${_arWeekdays[date.weekday - 1]}، ${date.day} ${_arMonths[date.month - 1]} ${date.year}';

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
