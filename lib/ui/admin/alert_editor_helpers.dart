import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show canonicalRoute, isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart' show FeatureSettings;
import '../../domain/media.dart' show MediaImage, MediaSource, isRelativeMediaPath;
import '../../domain/rules.dart' show normalizeDigits, toArabicDigits;
import '../../domain/time_format.dart' show formatDateTime;
import '../widgets/item_image.dart' show MediaImageView, MediaLoader;
import 'validators/admin_input_parsers.dart' show formatPickedDateTime, isValidUrl, parseFlexibleDateTime;

/// Semantic urgency presets backed by the existing integer `priority` field (`0..1000`).
const List<(int value, String labelKey)> alertUrgencyPresets = [
  (0, 'alertUrgencyNormal'),
  (50, 'alertUrgencyImportant'),
  (100, 'alertUrgencyUrgent'),
];

/// Schedule-aware visibility state of an alert evaluated in Cairo time.
enum AlertScheduleStatus { live, scheduled, expired, hidden }

/// Non-blocking validation state for the alert's optional "Learn more" link.
enum AlertPreviewLinkStatus { none, valid, disabled, invalid }

/// 1-tap quick-expiry presets for the alert `endsAt` field (Cairo wall-clock).
enum AlertExpiryPreset {
  plus2h('plus2h', 'alertExpiryPlus2h'),
  endOfToday('endOfToday', 'alertExpiryEndOfToday'),
  plus48h('plus48h', 'alertExpiryPlus48h'),
  plus7d('plus7d', 'alertExpiryPlus7d'),
  clear('clear', 'alertExpiryClear');

  final String keySuffix;
  final String labelKey;
  const AlertExpiryPreset(this.keySuffix, this.labelKey);
}

/// Parses a `startsAt` / `endsAt` text input into a UTC instant via Cairo wall time.
DateTime? parseAlertScheduleInstant(String raw) {
  final dt = parseFlexibleDateTime(raw);
  if (dt == null) return null;
  return CairoTime.at(dt.$1, dt.$2, dt.$3, dt.$4 * 60 + dt.$5).toUtc();
}

/// Evaluates whether an alert is `live`, `scheduled`, `expired`, or `hidden` at [now] in Cairo time.
AlertScheduleStatus resolveAlertScheduleStatus({
  required bool active,
  required bool visible,
  DateTime? startsAt,
  DateTime? endsAt,
  DateTime? now,
}) {
  if (!active || !visible) return AlertScheduleStatus.hidden;
  final current = (now ?? DateTime.now()).toUtc();
  if (endsAt != null && current.isAfter(endsAt)) return AlertScheduleStatus.expired;
  if (startsAt != null && current.isBefore(startsAt)) return AlertScheduleStatus.scheduled;
  return AlertScheduleStatus.live;
}

/// Formats a quick-expiry preset value as `"YYYY-MM-DD HH:mm"` in Cairo wall time (or `''` for clear).
String formatAlertExpiryPreset(AlertExpiryPreset preset, DateTime now) {
  if (preset == AlertExpiryPreset.clear) return '';
  final utcNow = now.toUtc();
  final cairoNow = CairoTime.fromInstant(utcNow);
  final target = switch (preset) {
    AlertExpiryPreset.plus2h => CairoTime.fromInstant(utcNow.add(const Duration(hours: 2))),
    AlertExpiryPreset.endOfToday => CairoTime.at(cairoNow.year, cairoNow.month, cairoNow.day, 23 * 60 + 59),
    AlertExpiryPreset.plus48h => CairoTime.fromInstant(utcNow.add(const Duration(hours: 48))),
    AlertExpiryPreset.plus7d => CairoTime.fromInstant(utcNow.add(const Duration(days: 7))),
    AlertExpiryPreset.clear => cairoNow,
  };
  return formatPickedDateTime(target);
}

/// Evaluates an alert's optional link for non-blocking preview warnings.
AlertPreviewLinkStatus evaluateAlertPreviewLink(
  String raw, {
  required FeatureSettings features,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return AlertPreviewLinkStatus.none;
  if (!isValidUrl(trimmed, allowPath: true)) return AlertPreviewLinkStatus.invalid;
  if (!isInternalAppLink(trimmed)) return AlertPreviewLinkStatus.valid;
  if (canonicalRoute(trimmed) == null) return AlertPreviewLinkStatus.invalid;
  final resolved = resolvePublicLink(
    trimmed,
    features: features,
    pageSlugs: pageSlugs,
    categorySlugs: categorySlugs,
  );
  return resolved == null ? AlertPreviewLinkStatus.disabled : AlertPreviewLinkStatus.valid;
}

({Color accent, Color bg, IconData icon, String tagKey}) _statusStyle(
  OccasionColors pal,
  AlertScheduleStatus status,
) =>
    switch (status) {
      AlertScheduleStatus.live => (
          accent: pal.success,
          bg: pal.surfaceAlt,
          icon: Icons.check_circle_outline_rounded,
          tagKey: 'alertPreviewStatusLive',
        ),
      AlertScheduleStatus.scheduled => (
          accent: pal.noticeInk,
          bg: pal.notice,
          icon: Icons.schedule_rounded,
          tagKey: 'alertPreviewStatusScheduled',
        ),
      AlertScheduleStatus.expired => (
          accent: pal.alert,
          bg: pal.alertGround,
          icon: Icons.event_busy_outlined,
          tagKey: 'alertPreviewStatusExpired',
        ),
      AlertScheduleStatus.hidden => (
          accent: pal.alert,
          bg: pal.alertGround,
          icon: Icons.visibility_off_outlined,
          tagKey: 'alertPreviewStatusHidden',
        ),
    };

String _statusNoticeKey(AlertScheduleStatus status) => switch (status) {
      AlertScheduleStatus.live => 'alert-publish-status-ready',
      AlertScheduleStatus.scheduled => 'alert-publish-status-scheduled',
      AlertScheduleStatus.expired => 'alert-publish-status-expired',
      AlertScheduleStatus.hidden => 'alert-publish-status-hidden',
    };

/// Clear publish-status indicator for an alert showing whether visitors will see it on save.
class AlertPublishStatusNotice extends StatelessWidget {
  final bool active;
  final bool visible;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final DateTime? now;

  const AlertPublishStatusNotice({
    super.key,
    required this.active,
    required this.visible,
    this.startsAt,
    this.endsAt,
    this.now,
  });

  String _message(BuildContext context, AlertScheduleStatus status) {
    final ar = context.isAr;
    return switch (status) {
      AlertScheduleStatus.live => context.tr('alertPublishReady'),
      AlertScheduleStatus.scheduled => context.tr(
          'alertPreviewScheduledDetail',
          {'t': formatDateTime(startsAt!, arabic: ar)},
        ),
      AlertScheduleStatus.expired => context.tr(
          'alertPreviewExpiredDetail',
          {'t': formatDateTime(endsAt!, arabic: ar)},
        ),
      AlertScheduleStatus.hidden => context.tr(
          !active && !visible
              ? 'alertPublishHiddenBoth'
              : (!active ? 'alertPublishHiddenInactive' : 'alertPublishHiddenInvisible'),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final status = resolveAlertScheduleStatus(
      active: active,
      visible: visible,
      startsAt: startsAt,
      endsAt: endsAt,
      now: now,
    );
    final style = _statusStyle(context.pal, status);
    return Container(
      key: ValueKey(_statusNoticeKey(status)),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: style.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(style.icon, size: 18, color: style.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${context.tr(style.tagKey)} — ${_message(context, status)}',
              style: TextStyle(color: style.accent, fontSize: 13, fontWeight: FontWeight.w700, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// Semantic urgency preset chips that write the corresponding `priority` integer.
class AlertPriorityPresets extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<int> onSelect;

  const AlertPriorityPresets({
    super.key,
    required this.controller,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final current = int.tryParse(normalizeDigits(controller.text.trim()));
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('alertUrgencyLabel'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.ink),
              ),
              const SizedBox(height: 6),
              Wrap(
                key: const ValueKey('alert-priority-presets'),
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (value, labelKey) in alertUrgencyPresets)
                    ChoiceChip(
                      key: ValueKey('alert-priority-preset-$value'),
                      label: Text('${context.tr(labelKey)} (${context.isAr ? toArabicDigits('$value') : '$value'})'),
                      selected: current == value,
                      selectedColor: pal.primary,
                      checkmarkColor: pal.onBar,
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: current == value ? pal.onBar : pal.primary,
                      ),
                      onSelected: (_) => onSelect(value),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 1-tap quick-expiry preset chips (`+2h`, `End of today`, `+48h`, `+7d`, `Clear`)
/// that populate the existing `endsAt` controller in Cairo wall-clock time.
class AlertExpiryPresets extends StatelessWidget {
  final TextEditingController controller;
  final DateTime Function() now;
  final ValueChanged<String> onSelect;

  const AlertExpiryPresets({
    super.key,
    required this.controller,
    required this.now,
    required this.onSelect,
  });

  Widget _chip(BuildContext context, AlertExpiryPreset preset) {
    final pal = context.pal;
    final isClear = preset == AlertExpiryPreset.clear;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: ActionChip(
        key: ValueKey('alert-expiry-preset-${preset.keySuffix}'),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        avatar: isClear ? Icon(Icons.close_rounded, size: 16, color: pal.muted) : null,
        label: Text(context.tr(preset.labelKey)),
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: isClear ? pal.muted : pal.primary,
        ),
        onPressed: () => onSelect(formatAlertExpiryPreset(preset, now())),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr('alertExpiryLabel'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.pal.ink),
          ),
          const SizedBox(height: 6),
          Wrap(
            key: const ValueKey('alert-expiry-presets'),
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final preset in AlertExpiryPreset.values) _chip(context, preset),
            ],
          ),
        ],
      ),
    );
  }
}

/// Draft values shown inside [AlertMobilePreviewCard].
class AlertPreviewDraft {
  final String titleAr, titleEn, bodyAr, bodyEn, link;
  final bool published;
  final AlertScheduleStatus? status;
  final MediaImage? image;
  final Uint8List? pendingImageBytes;
  final MediaLoader? imageLoader;
  final AlertPreviewLinkStatus? linkStatus;
  final bool englishEnabled;

  const AlertPreviewDraft({
    this.titleAr = '',
    this.titleEn = '',
    this.bodyAr = '',
    this.bodyEn = '',
    this.link = '',
    this.published = true,
    this.status,
    this.image,
    this.pendingImageBytes,
    this.imageLoader,
    this.linkStatus,
    this.englishEnabled = true,
  });

  AlertScheduleStatus get effectiveStatus =>
      status ?? (published ? AlertScheduleStatus.live : AlertScheduleStatus.hidden);

  AlertPreviewLinkStatus get effectiveLinkStatus =>
      linkStatus ?? (link.trim().isEmpty ? AlertPreviewLinkStatus.none : AlertPreviewLinkStatus.valid);

  bool get hasImage => pendingImageBytes != null || image != null;

  bool get isRelativeMediaImage =>
      image != null && image!.source == MediaSource.url && isRelativeMediaPath(image!.url);
}

/// Compact mobile-width preview card matching the public `AlertBanner` styling.
class AlertMobilePreviewCard extends StatefulWidget {
  final AlertPreviewDraft draft;

  const AlertMobilePreviewCard({super.key, required this.draft});

  @override
  State<AlertMobilePreviewCard> createState() => _AlertMobilePreviewCardState();
}

class _AlertMobilePreviewCardState extends State<AlertMobilePreviewCard> {
  bool? _previewAr;

  bool _effectivePreviewAr(BuildContext context) {
    if (!widget.draft.englishEnabled) return true;
    return _previewAr ?? context.isAr;
  }

  Widget _statusBadge(BuildContext context, AlertScheduleStatus status) {
    final style = _statusStyle(context.pal, status);
    return Container(
      key: const ValueKey('alert-preview-status-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: style.accent.withValues(alpha: 0.3)),
      ),
      child: Text(
        context.tr(style.tagKey),
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: style.accent),
      ),
    );
  }

  Widget _langToggle(BuildContext context, bool previewAr) {
    final pal = context.pal;
    Widget btn({required bool arabic, required String keyId, required String labelKey}) {
      final selected = previewAr == arabic;
      return ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: ChoiceChip(
          key: ValueKey(keyId),
          materialTapTargetSize: MaterialTapTargetSize.padded,
          label: Text(context.tr(labelKey)),
          selected: selected,
          selectedColor: pal.primary,
          checkmarkColor: pal.onBar,
          labelStyle: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? pal.onBar : pal.primary,
          ),
          onSelected: (_) => setState(() => _previewAr = arabic),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        btn(arabic: true, keyId: 'alert-preview-lang-ar', labelKey: 'alertPreviewLangAr'),
        btn(arabic: false, keyId: 'alert-preview-lang-en', labelKey: 'alertPreviewLangEn'),
      ],
    );
  }

  Widget _previewHeader(BuildContext context, AlertScheduleStatus status, bool previewAr) {
    final pal = context.pal;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Text(
          context.tr('mobilePreviewTitle'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.muted),
        ),
        _statusBadge(context, status),
        if (widget.draft.englishEnabled) _langToggle(context, previewAr),
      ],
    );
  }

  Widget _leadingVisual(BuildContext context) {
    final pal = context.pal;
    final d = widget.draft;
    if (!d.hasImage) return Icon(Icons.campaign_rounded, color: pal.alert);
    final placeholder = Center(child: Icon(Icons.image_outlined, size: 22, color: pal.alert));
    final content = d.pendingImageBytes != null
        ? Image.memory(d.pendingImageBytes!, fit: BoxFit.cover)
        : MediaImageView(
            image: d.image!,
            loader: d.imageLoader,
            keyed: false,
            fit: BoxFit.cover,
            placeholder: placeholder,
          );
    return ClipRRect(
      key: const ValueKey('alert-preview-thumbnail'),
      borderRadius: BorderRadius.circular(8),
      child: Container(width: 44, height: 44, color: pal.surfaceAlt, child: content),
    );
  }

  Widget? _mediaIndicator(BuildContext context) {
    final d = widget.draft;
    if (!d.hasImage) return null;
    final pal = context.pal;
    final labelKey = d.isRelativeMediaImage
        ? 'alertPreviewMediaPath'
        : (d.pendingImageBytes != null || d.image?.source == MediaSource.inline)
            ? 'alertPreviewMediaInline'
            : 'alertPreviewMediaUrl';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        key: const ValueKey('alert-preview-media-indicator'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: pal.surfaceAlt,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_outlined, size: 14, color: pal.muted),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                context.tr(labelKey),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _linkWarning(BuildContext context, AlertPreviewLinkStatus linkStatus) {
    if (linkStatus != AlertPreviewLinkStatus.disabled && linkStatus != AlertPreviewLinkStatus.invalid) {
      return null;
    }
    final pal = context.pal;
    final key = linkStatus == AlertPreviewLinkStatus.disabled ? 'alertPreviewLinkDisabled' : 'alertPreviewLinkInvalid';
    return Container(
      key: const ValueKey('alert-preview-link-warning'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: pal.notice,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.noticeEdge),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: pal.noticeInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr(key),
              style: TextStyle(color: pal.noticeInk, fontSize: 13, fontWeight: FontWeight.w600, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardBody(BuildContext previewCtx, {required bool previewAr, required bool showLearnMore}) {
    final pal = previewCtx.pal;
    final d = widget.draft;
    final title = pickBilingual(d.titleAr, d.titleEn, isAr: previewAr);
    final body = pickBilingual(d.bodyAr, d.bodyEn, isAr: previewAr);
    final empty = title.isEmpty;
    return Container(
      key: const ValueKey('alert-mobile-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.alertGround,
        borderRadius: BorderRadius.circular(14),
        border: BorderDirectional(start: BorderSide(color: pal.alert, width: 5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _leadingVisual(previewCtx),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  empty ? previewCtx.tr('alertPreviewEmpty') : title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: empty ? pal.muted : pal.alert,
                  ),
                ),
                if (body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(body, style: TextStyle(fontSize: 13.5, height: 1.5, color: pal.ink)),
                  ),
                ?_mediaIndicator(previewCtx),
                if (showLearnMore)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        previewCtx.tr('learnMore'),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.primary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    final status = d.effectiveStatus;
    final linkStatus = d.effectiveLinkStatus;
    final previewAr = _effectivePreviewAr(context);
    final showLearnMore = linkStatus == AlertPreviewLinkStatus.valid;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _previewHeader(context, status, previewAr),
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Localizations.override(
                context: context,
                locale: Locale(previewAr ? 'ar' : 'en'),
                child: Directionality(
                  textDirection: previewAr ? TextDirection.rtl : TextDirection.ltr,
                  child: Builder(
                    builder: (previewCtx) => _buildCardBody(
                      previewCtx,
                      previewAr: previewAr,
                      showLearnMore: showLearnMore,
                    ),
                  ),
                ),
              ),
            ),
          ),
          ?_linkWarning(context, linkStatus),
        ],
      ),
    );
  }
}
