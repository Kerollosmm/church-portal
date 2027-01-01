import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';

/// Optional test hook overriding external `wa.me` URL launch from Inbox.
@visibleForTesting
Future<bool> Function(String url)? debugLaunchInboxWhatsAppUrl;

/// Optional test override for web-platform popup fallback behavior.
@visibleForTesting
bool? debugInboxWhatsAppIsWeb;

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

/// Opens [request.url] in WhatsApp.
///
/// On web, `url_launcher_web` opens links with `noopener,noreferrer` and returns
/// `true` even when the browser blocks the popup, so we also copy
/// [request.replyText] and show a non-claiming SnackBar. On native platforms, a
/// `true` launch returns directly, while a failed/throwing launch falls back to
/// copying [request.replyText] with localized feedback via [request.onShowSnack].
Future<void> openInboxWhatsAppReply(
  BuildContext context,
  InboxWhatsAppLaunchRequest request,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final blockedCopiedMsg = context.tr('waLaunchBlockedCopied');
  final blockedFailedMsg = context.tr('waReplyLaunchCopyFailed');
  final webCopiedMsg = context.tr('waReplyWebCopied');
  final webFailedMsg = context.tr('waReplyWebCopyFailed');
  final isWeb = debugInboxWhatsAppIsWeb ?? kIsWeb;
  final launched = await _tryLaunchWhatsApp(request);
  if (!context.mounted) return;
  if (launched && !isWeb) return;
  final copied = await _tryCopyReply(request);
  if (!context.mounted) return;
  final message = launched
      ? (copied ? webCopiedMsg : webFailedMsg)
      : (copied ? blockedCopiedMsg : blockedFailedMsg);
  request.onShowSnack(
    messenger,
    SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 4),
    ),
  );
}
