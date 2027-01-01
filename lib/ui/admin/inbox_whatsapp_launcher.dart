import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';

/// Optional test hook overriding external `wa.me` URL launch from Inbox.
@visibleForTesting
Future<bool> Function(String url)? debugLaunchInboxWhatsAppUrl;

/// Callback that displays a fallback SnackBar via the Inbox undo coordinator.
typedef InboxSnackPresenter = void Function(ScaffoldMessengerState messenger, SnackBar bar);

/// Parameters for launching an Inbox WhatsApp reply with clipboard fallback.
class InboxWhatsAppLaunchRequest {
  final String url;
  final String replyText;
  final InboxSnackPresenter onShowSnack;

  const InboxWhatsAppLaunchRequest({
    required this.url,
    required this.replyText,
    required this.onShowSnack,
  });
}

Future<bool> _tryLaunchWhatsApp(InboxWhatsAppLaunchRequest request) async {
  final launcher = debugLaunchInboxWhatsAppUrl ?? openUrl;
  try {
    return await launcher(request.url);
  } catch (_) {
    return false;
  }
}

Future<bool> _tryCopyReply(InboxWhatsAppLaunchRequest request) async {
  try {
    await Clipboard.setData(ClipboardData(text: request.replyText));
    return true;
  } catch (_) {
    return false;
  }
}

/// Opens [request.url] in WhatsApp; if launching fails or throws, copies
/// [request.replyText] to the clipboard and displays a localized fallback
/// SnackBar via [request.onShowSnack].
Future<void> openInboxWhatsAppReply(
  BuildContext context,
  InboxWhatsAppLaunchRequest request,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final copiedMsg = context.tr('waLaunchBlockedCopied');
  final failedMsg = context.tr('waReplyLaunchCopyFailed');
  final launched = await _tryLaunchWhatsApp(request);
  if (launched || !context.mounted) return;
  final copied = await _tryCopyReply(request);
  if (!context.mounted) return;
  request.onShowSnack(
    messenger,
    SnackBar(
      content: Text(copied ? copiedMsg : failedMsg),
      duration: const Duration(seconds: 4),
    ),
  );
}
