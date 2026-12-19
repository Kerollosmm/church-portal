import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';
import '../../domain/season_preset.dart';
import 'admin_strings.dart';
import 'state_switch.dart';

/// Inline Behavior & Appearance panel embedded in the unified Season Workspace.
class SeasonBehaviorPanel extends StatelessWidget {
  final SeasonWorkspaceBehavior behavior;
  final String seasonKey;
  final OccasionConfig occasions;
  final TextEditingController pdfUrlController, liveUrlController;
  final String? liveUrlError;
  final SeasonPreset? activePreset;
  final DateTime now;
  final bool busy;
  final void Function(String option, bool value) onToggle;
  final VoidCallback? onOpenSchedule, onOpenPreview, onRestorePreset;

  const SeasonBehaviorPanel({
    super.key, required this.behavior, required this.seasonKey, required this.occasions,
    required this.pdfUrlController, required this.liveUrlController, required this.now,
    required this.onToggle, this.liveUrlError, this.activePreset, this.busy = false,
    this.onOpenSchedule, this.onOpenPreview, this.onRestorePreset,
  });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final seasonTheme = occasions.themeForSeason(seasonKey);
    final palette = seasonTheme == null ? null : occasions.paletteFor(seasonTheme);
    final themeLabel = seasonTheme == null ? null : context.pick(ThemePresets.labels[seasonTheme]![0], ThemePresets.labels[seasonTheme]![1]);
    final toggles = [
      (PresetOption.replaceRegular, const ValueKey('field-replacesRegular') as Key, 'presetOpt_replaceRegular', 'presetHint_replaceRegular', behavior.replacesRegular),
      (PresetOption.hideMeetings, const Key('season-behavior-hideMeetings'), 'swHideMeetings', 'presetHint_hideMeetings', behavior.hideMeetings),
      (PresetOption.weddingOff, const Key('season-behavior-weddingOff'), 'swHideWedding', 'presetHint_weddingOff', behavior.weddingOff),
      (PresetOption.heroMotionOff, const Key('season-behavior-heroMotionOff'), 'swCalmHero', 'presetHint_heroMotionOff', behavior.heroMotionOff),
    ];
    return Card(
      key: const Key('season-behavior-panel'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('swBehaviorTitle'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 4),
          Text(context.tr('swBehaviorHint'), style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.4)),
          const SizedBox(height: 8),
          for (final (opt, k, titleKey, hintKey, val) in toggles)
            _toggle(context, key: k, title: context.tr(titleKey), subtitle: context.tr(hintKey), value: val, onChanged: (v) => onToggle(opt, v)),
          _toggle(context, key: const Key('season-behavior-theme'), title: themeLabel == null ? context.tr('swApplyTheme') : '${context.tr('swApplyTheme')} — $themeLabel', subtitle: seasonTheme == null ? context.tr('swThemeNone') : context.tr('presetHint_theme'), value: seasonTheme != null && behavior.applyTheme, onChanged: seasonTheme == null ? null : (v) => onToggle(PresetOption.theme, v)),
          if (palette != null) _themeSwatchRow(context, palette),
          const SizedBox(height: 10),
          _urlField(key: const Key('season-behavior-pdfUrl'), controller: pdfUrlController, label: context.tr('presetOpt_pdf'), hint: 'https://drive.google.com/...', helper: context.tr('presetHint_pdf')),
          const SizedBox(height: 10),
          _urlField(key: const Key('season-behavior-liveUrl'), controller: liveUrlController, label: context.tr('swLiveUrl'), hint: 'https://youtube.com/...', helper: context.tr('presetHint_live'), errorText: liveUrlError),
          if (activePreset != null) ...[const SizedBox(height: 10), _presetStatusBar(context, activePreset!)],
          if (onOpenSchedule != null || onOpenPreview != null) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (onOpenSchedule != null) OutlinedButton.icon(key: const Key('season-workspace-schedule'), onPressed: busy ? null : onOpenSchedule, icon: const Icon(Icons.calendar_month_outlined, size: 18), label: Text(context.tr('swScheduleBtn'))),
              if (onOpenPreview != null) OutlinedButton.icon(key: const Key('season-workspace-preview'), onPressed: busy ? null : onOpenPreview, icon: const Icon(Icons.visibility_outlined, size: 18), label: Text(context.tr('swPreviewBtn'))),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _urlField({required Key key, required TextEditingController controller, required String label, required String hint, required String helper, String? errorText}) => TextField(
        key: key, controller: controller, enabled: !busy, keyboardType: TextInputType.url, textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 2, errorText: errorText),
      );

  Widget _toggle(BuildContext context, {required Key key, required String title, required String subtitle, required bool value, required ValueChanged<bool>? onChanged}) => AdminStateSwitch(
        key: key, contentPadding: EdgeInsets.zero, value: value, onChanged: busy ? null : onChanged,
        onLabel: context.tr('switch_enabled'), offLabel: context.tr('switch_disabled'),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: context.pal.muted)),
      );

  Widget _themeSwatchRow(BuildContext context, ThemePalette p) => Padding(
        key: const Key('season-theme-swatch'), padding: const EdgeInsets.symmetric(vertical: 4),
        child: Wrap(spacing: 10, runSpacing: 6, children: [
          for (final (id, label, color) in [
            ('background', context.tr('swSwatchBg'), Color(p.background)), ('surface', context.tr('swSwatchSurface'), Color(p.surface)),
            ('primary', context.tr('swSwatchPrimary'), Color(p.primary)), ('accent', context.tr('swSwatchAccent'), Color(p.onPrimaryAccent)),
          ])
            Row(key: ValueKey('season-swatch-$id'), mainAxisSize: MainAxisSize.min, children: [
              Container(width: 18, height: 18, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: context.pal.controlBorder))),
              const SizedBox(width: 5), Text(label, style: TextStyle(fontSize: 12, color: context.pal.muted)),
            ]),
        ]),
      );

  Widget _presetStatusBar(BuildContext context, SeasonPreset p) {
    final (labelKey, tint) = switch (p.phaseAt(now)) {
      SeasonPresetPhase.running => ('swBadgeActive', context.pal.success),
      SeasonPresetPhase.beforeStart => ('swBadgeStaged', context.pal.primary),
      SeasonPresetPhase.expired => ('swBadgeExpired', context.pal.muted),
    };
    return Container(
      key: const Key('season-workspace-preset-status'), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: context.pal.pillDecoration(tint, radius: 10, bordered: true),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
        Text(context.tr(labelKey), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: context.pal.pillForeground(tint))),
        if (onRestorePreset != null) TextButton.icon(key: const Key('season-workspace-restore-preset'), onPressed: busy ? null : onRestorePreset, icon: const Icon(Icons.restore_rounded, size: 18), label: Text(context.tr('presetRestore'))),
      ]),
    );
  }
}
