import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' as intl;
import 'package:material_ui/material_ui.dart';

import '../../core/app_date_symbols.dart';
import '../../domain/date_input.dart';

bool _isSupportedLocale(Locale locale) =>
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

/// Deferred-only scope that activates the `intl`-backed
/// [ArabicFlexibleDateLocalizationsDelegate] on routes that open
/// `showDatePicker` (`/contact`, `/admin`, and pushed admin editors/sheets).
///
/// Must NEVER be imported by eager entrypoints (`lib/app.dart`, `lib/main.dart`,
/// `lib/router.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/widgets/app_shell.dart`)
/// so Dart2JS places `package:intl` and `lib/core/app_date_symbols.dart` solely
/// in deferred chunks.
class DeferredDateLocalizationsScope extends StatelessWidget {
  final Widget child;
  const DeferredDateLocalizationsScope({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    return Localizations.override(
      context: context,
      delegates: const <LocalizationsDelegate<dynamic>>[
        ArabicFlexibleDateLocalizationsDelegate(),
      ],
      child: DatePickerTheme(
        data: DatePickerTheme.of(context).copyWith(locale: locale),
        child: child,
      ),
    );
  }
}

/// Provides full `intl`-backed [MaterialLocalizations] strictly for `ar`
/// (with flexible Arabic/Latin date parsing in `showDatePicker`) and `en`.
class ArabicFlexibleDateLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const ArabicFlexibleDateLocalizationsDelegate();

  static final Map<Locale, Future<MaterialLocalizations>> _cache =
      <Locale, Future<MaterialLocalizations>>{};

  @override
  bool isSupported(Locale locale) => _isSupportedLocale(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    assert(isSupported(locale));
    return _cache.putIfAbsent(locale, () {
      ensureAppDateIntlDataLoaded();
      final canonical = intl.Intl.canonicalizedLocale(locale.toString());
      final dateLocale = _resolveIntlLocale(
        canonical,
        locale.languageCode,
        intl.DateFormat.localeExists,
      );
      final numLocale = _resolveIntlLocale(
        canonical,
        locale.languageCode,
        intl.NumberFormat.localeExists,
      );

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
  bool shouldReload(covariant ArabicFlexibleDateLocalizationsDelegate old) =>
      false;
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
  DateTime? parseCompactDate(String? inputString) =>
      parseArabicFlexibleDate(inputString);
}
