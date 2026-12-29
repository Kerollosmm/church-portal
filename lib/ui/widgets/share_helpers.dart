import 'package:flutter/widgets.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../domain/models.dart';

void shareCardText(BuildContext context, {required String title, required String text}) => shareOrCopy(
      context, title: title, shareText: text, copyText: text,
      copiedMessage: context.tr('copied'), copyFailedMessage: context.tr('linkCopyFailed', {'u': text}),
    );

/// Resolves the parish name for public share payloads from [settings]
/// (`ChurchSettings.nameAr` in Arabic, `nameEn` in English), falling back to
/// the localized `appShort` string when settings are absent or blank.
String shareParishName(BuildContext context, ChurchSettings? settings) {
  final raw = context.isAr
      ? (settings?.nameAr.trim() ?? '')
      : (settings?.nameEn.trim().isNotEmpty == true
          ? settings!.nameEn.trim()
          : (settings?.nameAr.trim() ?? ''));
  return raw.isNotEmpty ? raw : context.tr('appShort');
}
