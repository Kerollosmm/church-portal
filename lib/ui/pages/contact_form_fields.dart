import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/rules.dart';
import '../widgets/common.dart';
import '../widgets/poster_system.dart';

const Map<String, List<String>> contactFormFieldsStrings = {
  'contactJumpPhones': ['التليفونات', 'Phones'],
  'contactJumpAddress': ['العنوان', 'Address'],
  'contactJumpMap': ['الخريطة', 'Map'],
  'contactJumpSocial': ['تابعنا', 'Follow us'],
  'contactJumpStripLabel': ['انتقال سريع لمعلومات الكنيسة', 'Quick jump to parish info'],
  'contactSendAnother': ['إرسال رسالة أخرى', 'Send another message'],
  'errFormSummary': ['يرجى مراجعة الحقول المطلوبة أعلاه', 'Please review the required fields above'],
  'contactCategory': ['نوع الرسالة', 'Message type'],
  'preferredDateHint': ['اختر التاريخ', 'YYYY-MM-DD'],
  'deceasedNameHint': ['أدخل اسم المنتقل', 'Enter the name of the deceased'],
  'weddingDatePolicyNote': ['لا تُعقد الأكاليل والأفراح أيام الأربعاء والجمعة أو خلال فترات الأصوام (ما عدا أيام الخماسين المقدسة وعيدَي الميلاد والغطاس).', 'Weddings are not held on Wednesdays, Fridays, or during Coptic fasting seasons (except during the Holy Fifty Days, Nativity, and Epiphany).'],
  'pickTime': ['اختر الوقت', 'Pick a time'],
};

/// RTL-mirrored schedule-send icon for queued contact submissions.
const IconData kContactScheduleSendRtlIcon =
    IconData(0xf012c, fontFamily: 'MaterialIcons', matchTextDirection: true);

/// Visual tone for the contact form submission status banner.
enum ContactStatusTone { success, queued, retrying, error }

/// Above-field label styled consistently for warm parchment poster forms.
Widget contactFieldLabel(BuildContext context, String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Text(
      text,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 13.5,
        height: 1.25,
        color: context.pal.poster.parchmentInk,
      ),
    ),
  );
}

/// Field-specific decoration overrides for [contactPosterFieldDecoration].
class ContactPosterFieldSpec {
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final int errorMaxLines;

  const ContactPosterFieldSpec({
    this.hintText,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.suffixIcon,
    this.errorMaxLines = 2,
  });
}

/// Consistent warm parchment input decoration for `/contact` form controls.
InputDecoration contactPosterFieldDecoration(
  BuildContext context, [
  ContactPosterFieldSpec spec = const ContactPosterFieldSpec(),
]) {
  final pal = context.pal;
  final poster = pal.poster;
  final enabledBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: pal.dark ? pal.controlBorder : poster.goldBorder, width: 1.4),
  );
  final focusedBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: pal.primary, width: 1.8),
  );
  final errorBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: pal.alert, width: 1.4),
  );
  return InputDecoration(
    isDense: true,
    hintText: spec.hintText,
    hintStyle: TextStyle(color: poster.parchmentMuted, fontSize: 14),
    helperText: spec.helperText,
    helperMaxLines: 2,
    helperStyle: TextStyle(color: poster.parchmentMuted, fontSize: 13, height: 1.35),
    errorText: spec.errorText,
    errorMaxLines: spec.errorMaxLines,
    errorStyle: TextStyle(color: pal.alert, fontSize: 13, fontWeight: FontWeight.w600),
    prefixIcon: spec.prefixIcon,
    suffixIcon: spec.suffixIcon,
    filled: true,
    fillColor: pal.dark ? pal.background : pal.surface,
    enabledBorder: enabledBorder,
    focusedBorder: focusedBorder,
    errorBorder: errorBorder,
    focusedErrorBorder: errorBorder,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  );
}

/// Localized Western-digit character counter with BiDi isolation for `/contact` text fields.
Widget contactLocalizedCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) {
  if (maxLength == null) return const SizedBox.shrink();
  final ratio = '${localDigits(context, '$currentLength')}/${localDigits(context, '$maxLength')}';
  return Text(
    posterIsolateBidi(ratio),
    style: TextStyle(
      color: context.pal.poster.parchmentMuted,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  );
}

/// Hall booking preferred date and time picker fields (stack vertically on
/// narrow mobile widths or enlarged text scales so labels/errors never clip).
class ContactBookingDateTimeFields extends StatelessWidget {
  final GlobalKey dateKey;
  final GlobalKey timeKey;
  final TextEditingController dateController;
  final TextEditingController timeController;
  final FocusNode dateFocus;
  final FocusNode timeFocus;
  final String? dateError;
  final String? timeError;
  final VoidCallback onPickDate;
  final VoidCallback onPickTime;

  const ContactBookingDateTimeFields({
    super.key,
    required this.dateKey,
    required this.timeKey,
    required this.dateController,
    required this.timeController,
    required this.dateFocus,
    required this.timeFocus,
    required this.dateError,
    required this.timeError,
    required this.onPickDate,
    required this.onPickTime,
  });

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    final dateLabel = '${context.tr('preferredDate')} *';
    final timeLabel = '${context.tr('preferredTime')} *';
    final dateField = KeyedSubtree(
      key: dateKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          contactFieldLabel(context, dateLabel),
          Semantics(
            label: dateLabel,
            child: TextField(
              key: const Key('preferredDate'),
              controller: dateController,
              focusNode: dateFocus,
              readOnly: true,
              onTap: onPickDate,
              textDirection: dateController.text.isNotEmpty ? TextDirection.ltr : null,
              decoration: contactPosterFieldDecoration(
                context,
                ContactPosterFieldSpec(
                  hintText: context.tr('preferredDateHint'),
                  errorText: dateError,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: context.tr('pickDate'),
                    icon: Icon(Icons.calendar_today_rounded, color: context.pal.goldText),
                    onPressed: onPickDate,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    final timeField = KeyedSubtree(
      key: timeKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          contactFieldLabel(context, timeLabel),
          Semantics(
            label: timeLabel,
            child: TextField(
              key: const Key('preferredTime'),
              controller: timeController,
              focusNode: timeFocus,
              readOnly: true,
              onTap: onPickTime,
              textDirection: timeController.text.isNotEmpty ? TextDirection.ltr : null,
              decoration: contactPosterFieldDecoration(
                context,
                ContactPosterFieldSpec(
                  hintText: context.tr('pickTime'),
                  errorText: timeError,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: context.tr('pickTime'),
                    icon: Icon(Icons.schedule_rounded, color: context.pal.goldText),
                    onPressed: onPickTime,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final rawScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final effectiveScale = rawScale < 1.0 ? 1.0 : rawScale;
        final stack = constraints.maxWidth / effectiveScale < 420 || effectiveScale > 1.2;
        if (!stack) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: dateField),
              const SizedBox(width: 10),
              Expanded(child: timeField),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [dateField, const SizedBox(height: 12), timeField],
        );
      },
    );
  }
}

/// Condolence booking deceased-name input field.
class ContactDeceasedNameField extends StatelessWidget {
  final GlobalKey fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String? errorText;
  final ValueChanged<String> onChanged;

  const ContactDeceasedNameField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.errorText,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    final label = '${context.tr('deceasedName')} *';
    return KeyedSubtree(
      key: fieldKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          contactFieldLabel(context, label),
          Semantics(
            label: label,
            child: TextField(
              key: const Key('deceasedName'),
              controller: controller,
              focusNode: focusNode,
              maxLength: contactNameMax,
              textInputAction: TextInputAction.next,
              onChanged: onChanged,
              buildCounter: contactLocalizedCounter,
              decoration: contactPosterFieldDecoration(
                context,
                ContactPosterFieldSpec(
                  hintText: context.tr('deceasedNameHint'),
                  errorText: errorText,
                  errorMaxLines: 3,
                  prefixIcon: Icon(Icons.local_florist_outlined, color: context.pal.goldText),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Warm parchment Poster inline notice callout for `/contact` policy and
/// privacy hints (light & dark themes, zero BackdropFilter/saveLayer).
class ContactPosterNoticeBox extends StatelessWidget {
  final IconData icon;
  final String text;
  final EdgeInsetsGeometry? margin;

  const ContactPosterNoticeBox({
    super.key,
    required this.icon,
    required this.text,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final bg = pal.dark ? pal.background : pal.surface;
    final borderColor = pal.dark ? pal.controlBorder : poster.goldBorder;
    final ink = pal.dark ? pal.ink : poster.parchmentInk;
    final iconColor = readableOn(pal.goldText, [bg]);
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Informational note about liturgical wedding date restrictions.
class ContactWeddingDatePolicyNote extends StatelessWidget {
  const ContactWeddingDatePolicyNote({super.key});

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    return ContactPosterNoticeBox(
      key: const Key('weddingDatePolicyNote'),
      icon: Icons.info_outline_rounded,
      text: context.tr('weddingDatePolicyNote'),
    );
  }
}

/// Live-region validation error summary shown above the submit button.
class ContactValidationSummary extends StatelessWidget {
  const ContactValidationSummary({super.key});

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('contactValidationSummary'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: context.pal.alert.withValues(alpha: 0.08),
          border: Border.all(color: context.pal.alert),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(Icons.warning_amber_rounded, color: context.pal.alert, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('errFormSummary'),
              style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Live-region status banner for sent, queued, retrying, or failed contact submissions.
class ContactStatusBanner extends StatelessWidget {
  final GlobalKey bannerKey;
  final String statusText;
  final ContactStatusTone tone;
  final bool isQueuedFailure;

  const ContactStatusBanner({
    super.key,
    required this.bannerKey,
    required this.statusText,
    required this.tone,
    required this.isQueuedFailure,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: bannerKey,
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Container(
          key: Key(tone == ContactStatusTone.queued
              ? 'contactQueuedStatus'
              : (tone == ContactStatusTone.error && isQueuedFailure
                  ? 'contactQueuedError'
                  : 'contactStatusBanner')),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: switch (tone) {
              ContactStatusTone.success => context.pal.success.withValues(alpha: 0.1),
              ContactStatusTone.queued || ContactStatusTone.retrying => context.pal.notice,
              ContactStatusTone.error => context.pal.alert.withValues(alpha: 0.1),
            },
            border: switch (tone) {
              ContactStatusTone.queued || ContactStatusTone.retrying => Border.all(color: context.pal.noticeEdge),
              ContactStatusTone.error => Border.all(color: context.pal.errorBorder),
              ContactStatusTone.success => null,
            },
            borderRadius: BorderRadius.circular(kBannerRadius),
          ),
          child: Row(children: [
            Icon(
              switch (tone) {
                ContactStatusTone.success => Icons.check_circle,
                ContactStatusTone.queued => kContactScheduleSendRtlIcon,
                ContactStatusTone.retrying => Icons.schedule_rounded,
                ContactStatusTone.error => Icons.error_outline,
              },
              color: switch (tone) {
                ContactStatusTone.success => context.pal.success,
                ContactStatusTone.queued || ContactStatusTone.retrying => context.pal.noticeInk,
                ContactStatusTone.error => context.pal.alert,
              },
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                statusText,
                style: tone == ContactStatusTone.queued || tone == ContactStatusTone.retrying
                    ? TextStyle(color: context.pal.noticeInk, fontWeight: FontWeight.w600)
                    : null,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Compact warm parchment parish-info jump strip rendered above [ContactForm] on
/// mobile viewports (`< 900px`) when parish info and the form are both enabled.
class ContactMobileJumpStrip extends StatelessWidget {
  final VoidCallback? onJumpPhones;
  final VoidCallback? onJumpAddress;
  final VoidCallback? onJumpMap;
  final VoidCallback? onJumpSocial;

  const ContactMobileJumpStrip({
    super.key,
    this.onJumpPhones,
    this.onJumpAddress,
    this.onJumpMap,
    this.onJumpSocial,
  });

  Widget _jumpAction(
    BuildContext context, {
    required Key buttonKey,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final bg = pal.dark ? pal.surface : poster.parchmentSurface;
    final fg = pal.dark ? pal.ink : poster.parchmentInk;
    final iconColor = pal.dark ? pal.ink : readableOn(pal.primary, [bg]);
    return OutlinedButton.icon(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: bg,
        foregroundColor: fg,
        side: BorderSide(color: pal.dark ? pal.controlBorder : poster.goldBorder, width: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      icon: Icon(icon, size: 17, color: iconColor),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    final actions = <Widget>[
      if (onJumpPhones != null)
        _jumpAction(
          context,
          buttonKey: const Key('contactJumpPhones'),
          icon: Icons.call_outlined,
          label: context.tr('contactJumpPhones'),
          onPressed: onJumpPhones!,
        ),
      if (onJumpAddress != null)
        _jumpAction(
          context,
          buttonKey: const Key('contactJumpAddress'),
          icon: Icons.location_on_outlined,
          label: context.tr('contactJumpAddress'),
          onPressed: onJumpAddress!,
        ),
      if (onJumpMap != null)
        _jumpAction(
          context,
          buttonKey: const Key('contactJumpMap'),
          icon: Icons.map_outlined,
          label: context.tr('contactJumpMap'),
          onPressed: onJumpMap!,
        ),
      if (onJumpPhones == null && onJumpAddress == null && onJumpMap == null && onJumpSocial != null)
        _jumpAction(
          context,
          buttonKey: const Key('contactJumpSocial'),
          icon: Icons.forum_outlined,
          label: context.tr('contactJumpSocial'),
          onPressed: onJumpSocial!,
        ),
    ];
    if (actions.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: context.tr('contactJumpStripLabel'),
      child: PosterSurfaceCard(
        key: const Key('contactMobileJumpStrip'),
        variant: PosterSurfaceVariant.parchment,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        radius: 14,
        elevated: false,
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: actions,
        ),
      ),
    );
  }
}

/// Warm parchment poster-themed 1-tap [ChoiceChip] meeting `>= 48x48dp` touch
/// targets and WCAG contrast across all seasonal themes (including dark Holy Week).
Widget contactPosterChoiceChip(
  BuildContext context, {
  Key? key,
  required String label,
  required bool selected,
  required ValueChanged<bool> onSelected,
}) {
  final pal = context.pal;
  final poster = pal.poster;
  final unselectedBg = pal.dark ? pal.surface : pal.background;
  final selectedBg = pal.dark
      ? (pal.barEdge ?? pal.bar)
      : Color.alphaBlend(poster.gold.withValues(alpha: 0.34), poster.parchmentSurface);
  final unselectedFg = pal.dark ? pal.ink : poster.parchmentInk;
  final selectedFg = pal.dark ? pal.onBar : poster.parchmentInk;
  final borderColor = selected
      ? (pal.dark ? pal.selectedChipBorder : poster.goldBorder)
      : (pal.dark ? pal.controlBorder : poster.goldBorder.withValues(alpha: 0.72));
  return ChoiceChip(
    key: key,
    label: Text(label),
    selected: selected,
    onSelected: onSelected,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    backgroundColor: unselectedBg,
    selectedColor: selectedBg,
    checkmarkColor: pal.dark ? pal.onBar : readableOn(pal.primary, [selectedBg]),
    labelStyle: TextStyle(
      fontFamily: AppFonts.body,
      fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
      fontSize: 14,
      color: selected ? selectedFg : unselectedFg,
    ),
    side: BorderSide(color: borderColor, width: selected ? 1.8 : 1.2),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
}

/// Bordered warm parchment confirmation receipt card displayed inside
/// [ContactForm] after a successful submission, summarizing the request and
/// offering a `>= 48x48dp` action to start a new message.
class ContactConfirmationReceipt extends StatelessWidget {
  final GlobalKey receiptKey;
  final String title;
  final String confirmationCopy;
  final String? categoryLabel;
  final String? occasionLabel;
  final String? dateTimeLabel;
  final bool anonymous;
  final VoidCallback onSendAnother;

  const ContactConfirmationReceipt({
    super.key,
    required this.receiptKey,
    required this.title,
    required this.confirmationCopy,
    this.categoryLabel,
    this.occasionLabel,
    this.dateTimeLabel,
    this.anonymous = false,
    required this.onSendAnother,
  });

  Widget _summaryRow(BuildContext context, {required String label, required String value}) {
    final pal = context.pal;
    final poster = pal.poster;
    final muted = pal.dark ? pal.muted : poster.parchmentMuted;
    final ink = pal.dark ? pal.ink : poster.parchmentInk;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label: ',
            style: TextStyle(color: muted, fontWeight: FontWeight.w700, fontSize: 13.5, height: 1.45),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(contactFormFieldsStrings);
    final pal = context.pal;
    final poster = pal.poster;
    final bg = pal.dark
        ? pal.surface
        : Color.alphaBlend(pal.success.withValues(alpha: 0.06), poster.parchmentSurface);
    final successColor = readableOn(pal.success, [bg]);
    final ink = pal.dark ? pal.ink : poster.parchmentInk;
    final borderColor = pal.dark ? pal.controlBorder : poster.goldBorder;
    final hasCategory = !anonymous && (categoryLabel?.trim().isNotEmpty ?? false);
    final hasOccasion = !anonymous && (occasionLabel?.trim().isNotEmpty ?? false);
    final hasDateTime = !anonymous && (dateTimeLabel?.trim().isNotEmpty ?? false);
    final hasDetails = hasCategory || hasOccasion || hasDateTime;

    return Padding(
      key: receiptKey,
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          key: const Key('contactConfirmationReceipt'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: successColor.withValues(alpha: pal.dark ? 0.22 : 0.12),
                      shape: BoxShape.circle,
                      border: Border.all(color: successColor.withValues(alpha: 0.45), width: 1.2),
                    ),
                    child: Icon(Icons.check_circle, color: successColor, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: ink,
                        fontWeight: FontWeight.w800,
                        fontSize: 16.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasDetails) ...[
                Divider(height: 22, color: borderColor.withValues(alpha: 0.45)),
                if (hasCategory) _summaryRow(context, label: context.tr('contactCategory'), value: categoryLabel!.trim()),
                if (hasOccasion) _summaryRow(context, label: context.tr('bookingType'), value: occasionLabel!.trim()),
                if (hasDateTime)
                  _summaryRow(
                    context,
                    label: context.tr('preferredDate'),
                    value: dateTimeLabel!.trim(),
                  ),
              ],
              Divider(height: 22, color: borderColor.withValues(alpha: 0.45)),
              KeyedSubtree(
                key: const Key('contactStatusBanner'),
                child: Text(
                  confirmationCopy,
                  style: TextStyle(color: ink, fontSize: 14.5, height: 1.55, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const Key('contactSendAnotherButton'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: pal.dark ? pal.background : poster.parchmentSurface,
                  foregroundColor: ink,
                  side: BorderSide(color: borderColor, width: 1.4),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                onPressed: onSendAnother,
                icon: Icon(Icons.edit_outlined, size: 18, color: pal.dark ? pal.ink : readableOn(pal.primary, [poster.parchmentSurface])),
                label: Text(context.tr('contactSendAnother')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
