// material_ui uses cupertino_ui's CupertinoLocalizations; importing it directly
// keeps our 2-locale delegate matched to MaterialApp without pulling all locales.
// ignore: depend_on_referenced_packages
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' as intl;
import 'package:material_ui/material_ui.dart';

import '../domain/date_input.dart';
import 'app_date_symbols.dart';

/// Application localization delegates scoped to Arabic (`ar`) and English
/// (`en`) only so Dart2JS tree-shakes ~78 unused Material/Widgets/Cupertino/intl
/// locales out of `main.dart.js`.
///
/// Includes flexible Arabic date parsing (Latin `0-9`, Arabic-Indic `٠-٩`,
/// Persian `۰-۹`, `d/M/y`, `y/M/d`, `/` and `-`) while leaving English `M/d/y`
/// untouched.
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  ArabicFlexibleDateLocalizationsDelegate(),
  AppWidgetsLocalizationsDelegate(),
  AppCupertinoLocalizationsDelegate(),
];

bool _isSupportedAppLocale(Locale locale) =>
    locale.languageCode == 'ar' || locale.languageCode == 'en';

String? _resolveIntlLocale(
  String canonicalLocale,
  String languageCode,
  bool Function(String) exists,
) {
  if (exists(canonicalLocale)) return canonicalLocale;
  if (exists(languageCode)) return languageCode;
  return null;
}

/// Provides [MaterialLocalizations] strictly for `ar` (with flexible
/// Arabic/Latin date parsing in `showDatePicker`) and `en`.
class ArabicFlexibleDateLocalizationsDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const ArabicFlexibleDateLocalizationsDelegate();

  static final Map<Locale, Future<MaterialLocalizations>> _cache = <Locale, Future<MaterialLocalizations>>{};

  @override
  bool isSupported(Locale locale) => _isSupportedAppLocale(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return _cache.putIfAbsent(locale, () {
      ensureAppDateIntlDataLoaded();
      final canonical = intl.Intl.canonicalizedLocale(locale.toString());
      final dateLocale = _resolveIntlLocale(canonical, locale.languageCode, intl.DateFormat.localeExists);
      final numLocale = _resolveIntlLocale(canonical, locale.languageCode, intl.NumberFormat.localeExists);

      final fullYearFormat = intl.DateFormat.y(dateLocale);
      final compactDateFormat = intl.DateFormat.yMd(dateLocale);
      final shortDateFormat = intl.DateFormat.yMMMd(dateLocale);
      final mediumDateFormat = intl.DateFormat.MMMEd(dateLocale);
      final longDateFormat = intl.DateFormat.yMMMMEEEEd(dateLocale);
      final yearMonthFormat = intl.DateFormat.yMMMM(dateLocale);
      final shortMonthDayFormat = intl.DateFormat.MMMd(dateLocale);
      final decimalFormat = intl.NumberFormat.decimalPattern(numLocale);
      final twoDigitZeroPaddedFormat = intl.NumberFormat('00', numLocale);

      final MaterialLocalizations loc = locale.languageCode == 'ar'
          ? _ArabicFlexibleMaterialLocalizations(
              fullYearFormat: fullYearFormat,
              compactDateFormat: compactDateFormat,
              shortDateFormat: shortDateFormat,
              mediumDateFormat: mediumDateFormat,
              longDateFormat: longDateFormat,
              yearMonthFormat: yearMonthFormat,
              shortMonthDayFormat: shortMonthDayFormat,
              decimalFormat: decimalFormat,
              twoDigitZeroPaddedFormat: twoDigitZeroPaddedFormat,
            )
          : MaterialLocalizationEn(
              fullYearFormat: fullYearFormat,
              compactDateFormat: compactDateFormat,
              shortDateFormat: shortDateFormat,
              mediumDateFormat: mediumDateFormat,
              longDateFormat: longDateFormat,
              yearMonthFormat: yearMonthFormat,
              shortMonthDayFormat: shortMonthDayFormat,
              decimalFormat: decimalFormat,
              twoDigitZeroPaddedFormat: twoDigitZeroPaddedFormat,
            );
      return SynchronousFuture<MaterialLocalizations>(loc);
    });
  }

  @override
  bool shouldReload(covariant ArabicFlexibleDateLocalizationsDelegate old) => false;
}

class _ArabicFlexibleMaterialLocalizations extends MaterialLocalizationAr {
  const _ArabicFlexibleMaterialLocalizations({
    required super.fullYearFormat,
    required super.compactDateFormat,
    required super.shortDateFormat,
    required super.mediumDateFormat,
    required super.longDateFormat,
    required super.yearMonthFormat,
    required super.shortMonthDayFormat,
    required super.decimalFormat,
    required super.twoDigitZeroPaddedFormat,
  });

  @override
  DateTime? parseCompactDate(String? inputString) => parseArabicFlexibleDate(inputString);
}

/// Provides [WidgetsLocalizations] strictly for `ar` (RTL) and `en` (LTR)
/// without pulling `flutter_localizations`'s 80-locale widget translation table.
class AppWidgetsLocalizationsDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const AppWidgetsLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isSupportedAppLocale(locale);

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return SynchronousFuture<WidgetsLocalizations>(
      locale.languageCode == 'ar' ? const ArabicWidgetsLocalizations() : const DefaultWidgetsLocalizations(),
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

/// Provides [CupertinoLocalizations] strictly for `ar` and `en` without pulling
/// `flutter_localizations`'s 80-locale Cupertino translation table.
class AppCupertinoLocalizationsDelegate extends LocalizationsDelegate<CupertinoLocalizations> {
  const AppCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isSupportedAppLocale(locale);

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return SynchronousFuture<CupertinoLocalizations>(
      locale.languageCode == 'ar'
          ? const ArabicCupertinoLocalizations()
          : const DefaultCupertinoLocalizations(),
    );
  }

  @override
  bool shouldReload(covariant AppCupertinoLocalizationsDelegate old) => false;
}

/// Minimal Arabic (`ar`) [CupertinoLocalizations] inheriting defaults from
/// [DefaultCupertinoLocalizations] so [MaterialApp] never warns on `ar` while
/// keeping `generated_cupertino_localizations.dart` out of `main.dart.js`.
class ArabicCupertinoLocalizations extends DefaultCupertinoLocalizations {
  const ArabicCupertinoLocalizations();

  @override
  String get copyButtonLabel => 'نسخ';

  @override
  String get cutButtonLabel => 'قص';

  @override
  String get pasteButtonLabel => 'لصق';

  @override
  String get selectAllButtonLabel => 'اختيار الكل';

  @override
  String get lookUpButtonLabel => 'بحث عام';

  @override
  String get searchWebButtonLabel => 'البحث على الويب';

  @override
  String get shareButtonLabel => 'مشاركة';

  @override
  String get searchTextFieldPlaceholderLabel => 'بحث';

  @override
  String get modalBarrierDismissLabel => 'تجاهل';

  @override
  String get backButtonLabel => 'رجوع';
}
