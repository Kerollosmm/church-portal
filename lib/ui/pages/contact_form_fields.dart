import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/rules.dart';
import '../widgets/common.dart';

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

  const ContactPosterFieldSpec({
    this.hintText,
    this.helperText,
    this.errorText,
    this.prefixIcon,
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
    errorMaxLines: 2,
    errorStyle: TextStyle(color: pal.alert, fontSize: 13, fontWeight: FontWeight.w600),
    prefixIcon: spec.prefixIcon,
    filled: true,
    fillColor: pal.dark ? pal.background : pal.surface,
    enabledBorder: enabledBorder,
    focusedBorder: focusedBorder,
    errorBorder: errorBorder,
    focusedErrorBorder: errorBorder,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  );
}

/// Localized Arabic-Indic / Latin character counter for `/contact` text fields.
Widget contactLocalizedCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) {
  if (maxLength == null) return const SizedBox.shrink();
  return Text(
    '${localDigits(context, '$currentLength')}/${localDigits(context, '$maxLength')}',
    style: TextStyle(
      color: context.pal.poster.parchmentMuted,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  );
}

/// Hall booking preferred date and time picker fields (side-by-side when >=300px).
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
    final dateField = KeyedSubtree(
      key: dateKey,
      child: TextField(
        key: const Key('preferredDate'),
        controller: dateController,
        focusNode: dateFocus,
        readOnly: true,
        onTap: onPickDate,
        textDirection: dateController.text.isNotEmpty ? TextDirection.ltr : null,
        decoration: InputDecoration(
          labelText: '${context.tr('preferredDate')} *',
          hintText: context.tr('preferredDateHint'),
          errorText: dateError,
          errorMaxLines: 3,
          suffixIcon: IconButton(
            tooltip: context.tr('pickDate'),
            icon: Icon(Icons.calendar_today_rounded, color: context.pal.goldText),
            onPressed: onPickDate,
          ),
        ),
      ),
    );
    final timeField = KeyedSubtree(
      key: timeKey,
      child: TextField(
        key: const Key('preferredTime'),
        controller: timeController,
        focusNode: timeFocus,
        readOnly: true,
        onTap: onPickTime,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: '${context.tr('preferredTime')} *',
          hintText: 'HH:MM',
          errorText: timeError,
          suffixIcon: IconButton(
            tooltip: context.tr('pickTime'),
            icon: Icon(Icons.schedule_rounded, color: context.pal.goldText),
            onPressed: onPickTime,
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 300) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: dateField),
              const SizedBox(width: 8),
              Expanded(child: timeField),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [dateField, const SizedBox(height: 8), timeField],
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
  Widget build(BuildContext context) => KeyedSubtree(
        key: fieldKey,
        child: TextField(
          key: const Key('deceasedName'),
          controller: controller,
          focusNode: focusNode,
          maxLength: contactNameMax,
          textInputAction: TextInputAction.next,
          onChanged: onChanged,
          decoration: InputDecoration(
            labelText: '${context.tr('deceasedName')} *',
            hintText: context.tr('deceasedNameHint'),
            errorText: errorText,
            prefixIcon: Icon(Icons.local_florist_outlined, color: context.pal.goldText),
          ),
        ),
      );
}

/// Informational note about liturgical wedding date restrictions.
class ContactWeddingDatePolicyNote extends StatelessWidget {
  const ContactWeddingDatePolicyNote({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('weddingDatePolicyNote'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.pal.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.pal.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline_rounded, size: 18, color: context.pal.goldText),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('weddingDatePolicyNote'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.pal.ink, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Live-region validation error summary shown above the submit button.
class ContactValidationSummary extends StatelessWidget {
  const ContactValidationSummary({super.key});

  @override
  Widget build(BuildContext context) {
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
