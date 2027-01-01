import 'package:flutter/widgets.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../domain/models.dart';

void shareCardText(BuildContext context, {required String title, required String text}) => shareOrCopy(
      context, title: title, shareText: text, copyText: text,
      copiedMessage: context.tr('copied'), copyFailedMessage: context.tr('linkCopyFailed', {'u': text}),
    );

/// Resolves the parish name for public share payloads from [settings]
/// (`ChurchSettings.nameAr` / `nameEn` with bilingual fallback via
/// `context.pick`), falling back to the localized `appShort` string when
/// settings are absent or both names are blank.
String shareParishName(BuildContext context, ChurchSettings? settings) {
  final raw = settings == null
      ? ''
      : context.pick(settings.nameAr, settings.nameEn).trim();
  return raw.isNotEmpty ? raw : context.tr('appShort');
}

/// "Call — Youth meeting": an action label plus the item it acts on.
String actionSemanticLabel(String action, String target) => target.isEmpty ? action : '$action — $target';

