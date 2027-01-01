import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';

/// Optional test hook overriding external `wa.me` URL launch from Inbox.
@visibleForTesting
Future<bool> Function(String url)? debugLaunchInboxWhatsAppUrl;

Future<bool> _tryLaunchWhatsApp(String url) async {
  final launcher = debugLaunchInboxWhatsAppUrl ?? openUrl;
  try {
    return await launcher(url);
  } catch (_) {
    return false;
  }
}

Future<bool> _tryCopyReply(String replyText) async {
  try {
    await Clipboard.setData(ClipboardData(text: replyText));
    return true;
  } catch (_) {
    return false;
  }
}

/// Opens [url] in WhatsApp; if launching fails or throws, copies [replyText]
/// to the clipboard and displays a localized fallback SnackBar via [onShowSnack].
Future<void> openInboxWhatsAppReply(
  BuildContext context, {
  required String url,
  required String replyText,
  required void Function(ScaffoldMessengerState messenger, SnackBar bar) onShowSnack,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final copiedMsg = context.tr('waLaunchBlockedCopied');
  final failedMsg = context.tr('waReplyLaunchCopyFailed');
  final launched = await _tryLaunchWhatsApp(url);
  if (launched || !context.mounted) return;
  final copied = await _tryCopyReply(replyText);
  if (!context.mounted) return;
  onShowSnack(
    messenger,
    SnackBar(
      content: Text(copied ? copiedMsg : failedMsg),
      duration: const Duration(seconds: 4),
    ),
  );
}
