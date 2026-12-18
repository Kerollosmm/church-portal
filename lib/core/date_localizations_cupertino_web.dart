import 'package:material_ui/material_ui.dart' show LocalizationsDelegate;

/// Web renders zero Cupertino widgets directly, so omit Cupertino localization
/// delegates from `main.dart.js`.
const List<LocalizationsDelegate<dynamic>> cupertinoLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[];
