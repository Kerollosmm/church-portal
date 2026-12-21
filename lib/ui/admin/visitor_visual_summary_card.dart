import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/media_url.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/models.dart';
import '../../domain/occasion_theme.dart';
import '../../domain/time_format.dart';
import '../../domain/today.dart';

/// Optional test hook overriding [openUrl] when tapping preview attachment links.
@visibleForTesting
Future<void> Function(String url)? debugLaunchPreviewUrl;

/// Pure resolved visitor-facing visual state for one simulated Cairo moment.
class VisitorVisualSummary {
  final ThemeResolution themeResolution;
  final ThemePalette themePalette;
  final bool effectiveHeroMotion;
  final TodaySettings today;
  final DateTime simInstant;
  final TopEvent? topEvent;
  final List<Season> pdfSeasons;

  const VisitorVisualSummary({
    required this.themeResolution,
    required this.themePalette,
    required this.effectiveHeroMotion,
    required this.today,
    required this.simInstant,
    required this.topEvent,
    required this.pdfSeasons,
  });
}

/// Compact, single-scroll summary card inside `ScheduleDatePreviewSheet` showing
/// the visitor's resolved occasion theme, swatches, hero-motion state, live
/// stream banner state, top home highlight, and active season program PDFs.
class VisitorVisualSummaryCard extends StatelessWidget {
  final VisitorVisualSummary summary;

  const VisitorVisualSummaryCard({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Card(
      key: const Key('preview-visual-summary'),
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      color: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.controlBorder.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SummaryHeader(title: context.tr('previewVisualSummaryTitle')),
            const SizedBox(height: 10),
            _ThemeSummaryRow(resolution: summary.themeResolution, palette: summary.themePalette),
            _divider(context),
            _HeroMotionSummaryRow(animated: summary.effectiveHeroMotion),
            _divider(context),
            _LiveStreamSummaryRow(today: summary.today, simInstant: summary.simInstant),
            _divider(context),
            _TopEventSummaryRow(today: summary.today, topEvent: summary.topEvent),
            if (summary.pdfSeasons.isNotEmpty) ...[
              _divider(context),
              _ProgramPdfsSummaryRow(seasons: summary.pdfSeasons),
            ],
          ],
        ),
      ),
    );
  }

  Widget _divider(BuildContext context) =>
      Divider(height: 18, thickness: 1, color: context.pal.controlBorder.withValues(alpha: 0.28));
}

class _SummaryHeader extends StatelessWidget {
  final String title;
  const _SummaryHeader({required this.title});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.visibility_outlined, size: 18, color: context.pal.primary),
          Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: context.pal.primary)),
        ],
      );
}

class _ThemeSummaryRow extends StatelessWidget {
  final ThemeResolution resolution;
  final ThemePalette palette;

  const _ThemeSummaryRow({required this.resolution, required this.palette});

  @override
  Widget build(BuildContext context) {
    final themeName = _themeName(context, resolution.theme);
    final sourceLabel = _themeSourceLabel(context, resolution.source);
    return Column(
      key: const Key('preview-summary-theme'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rowTitle(context, Icons.palette_outlined, context.tr('previewSummaryTheme')),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(themeName, key: const Key('preview-summary-theme-name'), style: const TextStyle(fontWeight: FontWeight.w700)),
            _statusPill(
              context,
              key: const Key('preview-summary-theme-source'),
              label: sourceLabel,
              color: context.pal.goldText,
            ),
          ],
        ),
        const SizedBox(height: 8),
        _PaletteSwatches(palette: palette),
      ],
    );
  }
}

class _PaletteSwatches extends StatelessWidget {
  final ThemePalette palette;
  const _PaletteSwatches({required this.palette});

  @override
  Widget build(BuildContext context) {
    final swatches = [
      ('background', context.tr('wsSwatchBg'), palette.background),
      ('surface', context.tr('wsSwatchSurface'), palette.surface),
      ('primary', context.tr('wsSwatchPrimary'), palette.primary),
      ('accent', context.tr('wsSwatchAccent'), palette.script),
    ];
    return Wrap(
      key: const Key('preview-summary-swatches'),
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final (role, label, argb) in swatches)
          Container(
            key: ValueKey('preview-swatch-$role'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: context.pal.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.pal.controlBorder.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  key: ValueKey('preview-swatch-color-$role'),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: Color(argb),
                    shape: BoxShape.circle,
                    border: Border.all(color: context.pal.controlBorder),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: TextStyle(fontSize: 12, color: context.pal.ink))),
              ],
            ),
          ),
      ],
    );
  }
}

class _HeroMotionSummaryRow extends StatelessWidget {
  final bool animated;
  const _HeroMotionSummaryRow({required this.animated});

  @override
  Widget build(BuildContext context) {
    final label = context.tr(animated ? 'previewHeroMotionAnimated' : 'previewHeroMotionCalm');
    final color = animated ? context.pal.success : context.pal.goldText;
    return Column(
      key: const Key('preview-summary-hero-motion'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rowTitle(context, Icons.motion_photos_on_outlined, context.tr('previewSummaryHeroMotion')),
        const SizedBox(height: 6),
        _statusPill(context, key: const Key('preview-summary-hero-motion-state'), label: label, color: color),
      ],
    );
  }
}

class _LiveStreamSummaryRow extends StatelessWidget {
  final TodaySettings today;
  final DateTime simInstant;

  const _LiveStreamSummaryRow({required this.today, required this.simInstant});

  @override
  Widget build(BuildContext context) {
    final active = today.liveOn(simInstant);
    return Column(
      key: const Key('preview-summary-live'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rowTitle(context, Icons.live_tv_rounded, context.tr('previewSummaryLive')),
        const SizedBox(height: 6),
        if (!active)
          _statusPill(
            context,
            key: const Key('preview-summary-live-off'),
            label: context.tr('previewLiveOff'),
            color: context.pal.muted,
          )
        else
          _activeLiveDetails(context),
      ],
    );
  }

  Widget _activeLiveDetails(BuildContext context) {
    final customLabel = today.liveLabelFor(arabic: context.isAr);
    final bannerLabel = customLabel.isNotEmpty ? customLabel : context.tr('liveNow');
    final endsAt = today.liveEndsAt;
    return Column(
      key: const Key('preview-summary-live-active'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _statusPill(context, label: context.tr('previewLiveActive'), color: context.pal.alert),
        const SizedBox(height: 6),
        Text(bannerLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            ltrIsolate(today.liveUrl.trim()),
            key: const Key('preview-summary-live-url'),
            style: TextStyle(fontSize: 12.5, color: context.pal.muted),
            softWrap: true,
          ),
        ),
        if (endsAt != null) ...[
          const SizedBox(height: 2),
          Text(
            context.tr('previewLiveUntil', {'t': _formatInstant(context, endsAt, simInstant)}),
            key: const Key('preview-summary-live-until'),
            style: TextStyle(fontSize: 12.5, color: context.pal.muted),
          ),
        ],
      ],
    );
  }
}

class _TopEventSummaryRow extends StatelessWidget {
  final TodaySettings today;
  final TopEvent? topEvent;

  const _TopEventSummaryRow({required this.today, required this.topEvent});

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('preview-summary-top-event'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rowTitle(context, Icons.auto_awesome_outlined, context.tr('previewSummaryTopEvent')),
        const SizedBox(height: 6),
        if (!today.topEvent)
          Text(
            context.tr('previewTopEventOff'),
            key: const Key('preview-summary-top-event-off'),
            style: TextStyle(color: context.pal.muted, height: 1.45),
          )
        else if (topEvent == null)
          Text(
            context.tr('previewTopEventNone'),
            key: const Key('preview-summary-top-event-none'),
            style: TextStyle(color: context.pal.muted, height: 1.45),
          )
        else
          _TopEventDetails(event: topEvent!),
      ],
    );
  }
}

class _TopEventDetails extends StatelessWidget {
  final TopEvent event;
  const _TopEventDetails({required this.event});

  @override
  Widget build(BuildContext context) {
    final kicker = switch (event.kind) {
      TopEventKind.church => context.tr('todayEvent'),
      TopEventKind.service => context.tr(event.tonight ? 'tonightProgramme' : 'todayProgramme'),
      TopEventKind.feast => context.tr('todayFeast'),
      TopEventKind.commemoration => context.tr('todayCommemoration'),
    };
    final title = context.pick(event.titleAr, event.titleEn).trim();
    final meta = _extractMeta(context, event);
    return Column(
      key: const Key('preview-summary-top-event-content'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          kicker,
          key: const Key('preview-summary-top-event-kicker'),
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: context.pal.goldText),
        ),
        const SizedBox(height: 2),
        Text(title, key: const Key('preview-summary-top-event-title'), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (meta.range.isNotEmpty) ...[
          const SizedBox(height: 2),
          _BidiRangeText(meta.range, key: const Key('preview-summary-top-event-time')),
        ],
        if (meta.speaker.isNotEmpty)
          Text('${context.tr('speakerLabel')}: ${meta.speaker}', style: TextStyle(fontSize: 13, color: context.pal.ink)),
        if (meta.topic.isNotEmpty)
          Text('${context.tr('topicLabel')}: ${meta.topic}', style: TextStyle(fontSize: 13, color: context.pal.muted)),
        for (final line in meta.extraLines)
          Text('• $line', style: TextStyle(fontSize: 13, color: context.pal.muted)),
      ],
    );
  }
}

({String range, String speaker, String topic, List<String> extraLines}) _extractMeta(
  BuildContext context,
  TopEvent e,
) {
  if (e.service case final o?) {
    final l = o.liturgy;
    return (
      range: _formatRange(context.isAr, l.start, l.end),
      speaker: context.pick(l.program.speakerAr, l.program.speakerEn).trim(),
      topic: context.pick(l.program.topicAr, l.program.topicEn).trim(),
      extraLines: const [],
    );
  }
  if (e.event case final ev?) {
    return (
      range: ev.start.isEmpty ? '' : _formatRange(context.isAr, ev.start, ev.end),
      speaker: context.pick(ev.speakerAr, ev.speakerEn).trim(),
      topic: context.pick(ev.topicAr, ev.topicEn).trim(),
      extraLines: const [],
    );
  }
  final lines = context.isAr || e.linesEn.isEmpty ? e.linesAr : e.linesEn;
  return (
    range: '',
    speaker: '',
    topic: '',
    extraLines: [for (final l in lines) if (l.trim().isNotEmpty) l.trim()],
  );
}

class _ProgramPdfsSummaryRow extends StatelessWidget {
  final List<Season> seasons;
  const _ProgramPdfsSummaryRow({required this.seasons});

  @override
  Widget build(BuildContext context) => Column(
        key: const Key('preview-summary-pdfs'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _rowTitle(context, Icons.picture_as_pdf_outlined, context.tr('previewSummaryProgramPdfs')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in seasons) _pdfButton(context, s),
            ],
          ),
        ],
      );

  Widget _pdfButton(BuildContext context, Season s) {
    final p = s.program;
    final custom = context.pick(p.attachmentLabelAr, p.attachmentLabelEn).trim();
    final baseLabel = custom.isNotEmpty ? custom : context.tr('programPdf');
    final seasonName = context.pick(s.nameAr, s.nameEn).trim();
    final label = seasons.length > 1 && seasonName.isNotEmpty ? '$baseLabel — $seasonName' : baseLabel;
    final resolved = resolveMediaUrl(p.attachmentUrl);
    return OutlinedButton.icon(
      key: ValueKey('preview-pdf-${s.id}'),
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: () {
        final launcher = debugLaunchPreviewUrl ?? openUrl;
        launcher(resolved);
      },
      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
      label: Text(label, softWrap: true),
    );
  }
}

class _BidiRangeText extends StatelessWidget {
  final String raw;
  const _BidiRangeText(this.raw, {super.key});

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final text = ar ? '\u2067$raw\u2069' : '\u2066$raw\u2069';
    return Text(
      text,
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      style: TextStyle(fontSize: 13, color: context.pal.muted),
    );
  }
}

Widget _rowTitle(BuildContext context, IconData icon, String label) => Row(
      children: [
        Icon(icon, size: 16, color: context.pal.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: context.pal.ink),
          ),
        ),
      ],
    );

Widget _statusPill(BuildContext context, {Key? key, required String label, required Color color}) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );

String _themeName(BuildContext context, String key) {
  final pair = ThemePresets.labels[key] ?? ThemePresets.labels[ThemePresets.goldenHour]!;
  return context.pick(pair[0], pair[1]);
}

String _themeSourceLabel(BuildContext context, ThemeSource source) => switch (source) {
      ThemeSource.season => context.tr('previewThemeSourceSeason'),
      ThemeSource.schedule => context.tr('previewThemeSourceSchedule'),
      ThemeSource.easter => context.tr('previewThemeSourceEaster'),
      ThemeSource.manual || ThemeSource.fallback => context.tr('previewThemeSourceManual'),
    };

String _formatRange(bool arabic, String start, String end) =>
    arabic ? formatRangeArabic(start, end) : formatRangeLatin(start, end);

String _formatInstant(BuildContext context, DateTime instant, DateTime refInstant) {
  final c = CairoTime.fromInstant(instant);
  final hm = '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
  final timeText = context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);
  final isolatedTime = context.isAr ? '\u2067$timeText\u2069' : '\u2066$timeText\u2069';
  if (CairoTime.isSameDay(c, CairoTime.fromInstant(refInstant))) return isolatedTime;
  return '${formatDate(c, arabic: context.isAr)} · $isolatedTime';
}
