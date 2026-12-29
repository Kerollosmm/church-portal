import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show Clipboard, ClipboardData, MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/models.dart';
import '../domain/rules.dart';
import 'l10n.dart';
import 'share_stub.dart'
    if (dart.library.js_interop) 'share_web.dart'
    if (dart.library.io) 'share_io.dart' as share_impl;

/// Outcome of [shareOrCopy].
enum ShareOutcome { shared, cancelled, copied, copyFailed }

const _deviceChannel = MethodChannel('church_portal/device');

/// Optional test hook overriding native Web / Android share sheet calls.
@visibleForTesting
Future<ShareOutcome?> Function({
  required String title,
  required String text,
  String? url,
})? debugNativeShare;

/// Optional test hook overriding whether [shareOrCopy] runs the Android
/// `MethodChannel('church_portal/device')` `ACTION_SEND` path.
@visibleForTesting
bool Function()? debugIsAndroidShare;

/// Copies [text] to the clipboard and displays consistent SnackBar feedback
/// (showing a selectable manual copy fallback when clipboard access is denied).
Future<bool> copyTextWithFeedback(
  BuildContext context, {
  required String text,
  required String copiedMessage,
  required String copyFailedMessage,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await Clipboard.setData(ClipboardData(text: text));
    messenger
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(copiedMessage), duration: const Duration(seconds: 2)),
      );
    return true;
  } catch (_) {
    messenger
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: SelectableText(copyFailedMessage),
          duration: const Duration(seconds: 8),
        ),
      );
    return false;
  }
}

/// Attempts native OS share (`navigator.share` on Web, `ACTION_SEND` on
/// Android); when unavailable or unsupported, falls back cleanly to clipboard
/// copy via [copyTextWithFeedback]. User dismissal (`ShareOutcome.cancelled`)
/// completes silently without touching the clipboard.
Future<ShareOutcome> shareOrCopy(
  BuildContext context, {
  required String title,
  required String shareText,
  String? shareUrl,
  required String copyText,
  required String copiedMessage,
  required String copyFailedMessage,
}) async {
  ShareOutcome? nativeOutcome;
  final hook = debugNativeShare;
  if (hook != null) {
    nativeOutcome = await hook(title: title, text: shareText, url: shareUrl);
  } else if (kIsWeb) {
    final result = await share_impl.tryWebNativeShare(
      title: title,
      text: shareText,
      url: shareUrl,
    );
    nativeOutcome = switch (result) {
      'shared' => ShareOutcome.shared,
      'cancelled' => ShareOutcome.cancelled,
      _ => null,
    };
  } else if (debugIsAndroidShare?.call() ?? share_impl.isNativeAndroidShareSupported) {
    try {
      final ok = await _deviceChannel.invokeMethod<bool>('shareText', {
        'text': shareText,
        if (title.trim().isNotEmpty) 'subject': title.trim(),
      });
      if (ok == true) nativeOutcome = ShareOutcome.shared;
    } catch (_) {
      nativeOutcome = null;
    }
  }

  if (nativeOutcome == ShareOutcome.shared) {
    return ShareOutcome.shared;
  }
  if (nativeOutcome == ShareOutcome.cancelled) {
    // Web Share `AbortError` can indicate either user dismissal or zero share targets:
    // never overwrite the clipboard automatically, but offer an explicit Copy action.
    if (context.mounted) {
      final hint = context.tr('shareCancelledHint');
      final copyLabel = context.tr('copy');
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(hint),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: copyLabel,
              onPressed: () {
                copyTextWithFeedback(
                  context,
                  text: copyText,
                  copiedMessage: copiedMessage,
                  copyFailedMessage: copyFailedMessage,
                );
              },
            ),
          ),
        );
    }
    return ShareOutcome.cancelled;
  }
  if (!context.mounted) return ShareOutcome.copyFailed;
  final copied = await copyTextWithFeedback(
    context,
    text: copyText,
    copiedMessage: copiedMessage,
    copyFailedMessage: copyFailedMessage,
  );
  return copied ? ShareOutcome.copied : ShareOutcome.copyFailed;
}

const _allowedUrlSchemes = {'https', 'http', 'tel', 'mailto'};

bool _isHttpUri(Uri? uri) =>
    uri != null &&
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    uri.host.isNotEmpty;

Future<bool> openUrl(String url, {bool sameTab = false}) async {
  final t = url.trim();
  if (t.isEmpty) return false;
  var uri = Uri.tryParse(t);
  if (uri == null) return false;
  // Scheme-less links (e.g. "facebook.com/church" or "//example.org") would be
  // resolved relative to the portal on web; treat them as https.
  if (!uri.hasScheme) {
    uri = Uri.tryParse(t.startsWith('//') ? 'https:$t' : 'https://$t');
    if (uri == null) return false;
  }
  if (!_allowedUrlSchemes.contains(uri.scheme)) return false;
  final external = uri.scheme == 'http' || uri.scheme == 'https';
  if (external && uri.host.isEmpty) return false;
  try {
    return await launchUrl(
      uri,
      mode: external ? LaunchMode.externalApplication : LaunchMode.platformDefault,
      webOnlyWindowName: (external && !sameTab) ? '_blank' : '_self',
    );
  } catch (_) {
    return false;
  }
}

Future<bool> callPhone(String number) => openUrl(telLink(number));

Future<bool> openWhatsApp(String number, {String? text}) => openUrl(whatsappLink(number, text: text));

/// Google Maps search URL for the church.
String mapsSearchUrl(ChurchSettings s) {
  final custom = s.mapsUrl.trim();
  if (custom.isNotEmpty && _isHttpUri(Uri.tryParse(custom))) return custom;
  final q = s.mapsQuery.isNotEmpty ? s.mapsQuery : s.addressAr;
  return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(q)}';
}

/// Turn-by-turn directions from the visitor's current GPS position.
String mapsDirectionsUrl(ChurchSettings s) {
  final dest = s.mapsQuery.isNotEmpty
      ? s.mapsQuery
      : (s.lat != null && s.lng != null ? '${s.lat},${s.lng}' : s.addressAr);
  return 'https://www.google.com/maps/dir/?api=1&destination=${Uri.encodeComponent(dest)}&travelmode=driving';
}

/// Keyless embeddable map URL (iframe); [lang] sets the map labels' language
/// (`hl`), so English visitors get English labels.
String mapsEmbedUrl(ChurchSettings s, {String lang = 'ar'}) {
  final q = s.mapsQuery.isNotEmpty ? s.mapsQuery : s.addressAr;
  return 'https://maps.google.com/maps?q=${Uri.encodeComponent(q)}&z=16&output=embed&hl=${Uri.encodeComponent(lang)}';
}
