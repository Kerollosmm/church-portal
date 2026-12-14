import 'package:material_ui/material_ui.dart';

import 'document_lang.dart' show formatDocumentTitle, routeTitleKeyForPath;
import 'l10n.dart';

/// Builds localized browser `<title>` values for web routes (ADR-189).
extension DocumentTitleX on BuildContext {
  /// Formats a localized browser `<title>` for [topic] paired with `appShort`.
  String documentTitle([String? topic]) => formatDocumentTitle(topic: topic, siteName: tr('appShort'));

  /// Localized default browser `<title>` for [path] using static route labels.
  String routeDocumentTitle(String path) {
    final key = routeTitleKeyForPath(path);
    return documentTitle(key == null ? null : tr(key));
  }
}
