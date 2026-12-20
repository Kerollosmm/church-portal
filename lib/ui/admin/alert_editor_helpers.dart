import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/rules.dart' show normalizeDigits, toArabicDigits;

/// Semantic urgency presets backed by the existing integer `priority` field (`0..1000`).
const List<(int value, String labelKey)> alertUrgencyPresets = [
  (0, 'alertUrgencyNormal'),
  (50, 'alertUrgencyImportant'),
  (100, 'alertUrgencyUrgent'),
];

/// Clear publish-status indicator for an alert showing whether visitors will see it on save.
class AlertPublishStatusNotice extends StatelessWidget {
  final bool active;
  final bool visible;

  const AlertPublishStatusNotice({
    super.key,
    required this.active,
    required this.visible,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final published = active && visible;
    final Color accent = published ? pal.success : pal.alert;
    final Color bg = published ? pal.surfaceAlt : pal.alertGround;
    final IconData icon = published ? Icons.check_circle_outline_rounded : Icons.visibility_off_outlined;
    final String msg = published
        ? context.tr('alertPublishReady')
        : context.tr(!active && !visible
            ? 'alertPublishHiddenBoth'
            : (!active ? 'alertPublishHiddenInactive' : 'alertPublishHiddenInvisible'));

    return Container(
      key: ValueKey(published ? 'alert-publish-status-ready' : 'alert-publish-status-hidden'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w700, height: 1.4),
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

/// Draft values shown inside [AlertMobilePreviewCard].
class AlertPreviewDraft {
  final String titleAr, titleEn, bodyAr, bodyEn, link;
  final bool published;

  const AlertPreviewDraft({
    this.titleAr = '',
    this.titleEn = '',
    this.bodyAr = '',
    this.bodyEn = '',
    this.link = '',
    this.published = true,
  });
}

/// Compact mobile-width preview card matching the public `AlertBanner` styling.
class AlertMobilePreviewCard extends StatelessWidget {
  final AlertPreviewDraft draft;

  const AlertMobilePreviewCard({super.key, required this.draft});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(draft.titleAr.trim(), draft.titleEn.trim());
    final body = context.pick(draft.bodyAr.trim(), draft.bodyEn.trim());
    final hasLink = draft.link.trim().isNotEmpty;
    final empty = title.isEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _previewHeader(context, published: draft.published),
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Container(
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
                    Icon(Icons.campaign_rounded, color: pal.alert),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            empty ? context.tr('alertPreviewEmpty') : title,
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
                          if (hasLink)
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  context.tr('learnMore'),
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.primary),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewHeader(BuildContext context, {required bool published}) {
    final pal = context.pal;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          context.tr('mobilePreviewTitle'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.muted),
        ),
        if (!published)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: pal.alertGround,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              context.tr('previewHiddenTag'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.alert),
            ),
          ),
      ],
    );
  }
}
