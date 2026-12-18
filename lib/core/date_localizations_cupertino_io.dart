// material_ui appends DefaultCupertinoLocalizations.delegate (en-only), which
// triggers a debug assertion on Locale('ar') unless a CupertinoLocalizations
// delegate also supports 'ar'. Kept IO-only so web main.dart.js never pulls
// AppCupertinoLocalizationsDelegate or ArabicCupertinoLocalizations.
// ignore: depend_on_referenced_packages
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show Locale, LocalizationsDelegate;

const List<LocalizationsDelegate<dynamic>> cupertinoLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[AppCupertinoLocalizationsDelegate()];

/// Provides [CupertinoLocalizations] strictly for `ar` and `en` on native IO /
/// VM tests without pulling `flutter_localizations`'s 80-locale table.
class AppCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const AppCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'ar' || locale.languageCode == 'en';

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
/// [DefaultCupertinoLocalizations].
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
