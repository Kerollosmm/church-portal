import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart' show toWesternDigits;
import '../../state/providers.dart';
import 'common.dart';

/// Venue / audience labels of a programme (ADR-041): the admin lists in
/// settings/features (defaults when none). An unknown key shows nothing.
String venueLabel(BuildContext context, ProgramOptions o, String key) {
  final v = o.venue(key);
  return v == null ? '' : context.pick(v.labelAr, v.labelEn);
}

String audienceLabel(BuildContext context, ProgramOptions o, String key) {
  final v = o.audience(key);
  return v == null ? '' : context.pick(v.labelAr, v.labelEn);
}

/// Where a service is held, for one-line summaries: its free-text place, else
/// its venue's label ('' when neither; ADR-043, Holy Week sim B2).
String servicePlace(BuildContext context, ProgramOptions o, Liturgy l) {
  final place = context.pick(l.placeAr, l.placeEn).trim();
  return place.isNotEmpty ? place : venueLabel(context, o, l.program.venue);
}

/// "Name — place", or just the name when there is no place (no dangling dash).
String serviceWithPlace(BuildContext context, ProgramOptions o, Liturgy l) {
  final name = context.pick(l.nameAr, l.nameEn);
  final place = servicePlace(context, o, l);
  return place.isEmpty ? name : '$name — $place';
}

/// Speaker, topic, choir, venue, audience and the PDF / Drive link of a
/// liturgy, meeting or season (ADR-041). Renders nothing for an item
/// without programme details, so existing cards look exactly as before.
class ProgramDetails extends ConsumerWidget {
  final ProgramInfo program;

  /// Hide the venue (the card already shows it as its place line).
  final bool showVenue;

  /// "At the same time: …" line for services held in parallel elsewhere.
  final String parallelText;

  /// «وبعدها ٠٧:٠٠ ص: …» lines for parallel services that start later, while
  /// this one runs (ADR-053), already worded ([parallelThenLine]).
  final List<String> parallelThen;

  /// When true, renders high-contrast cream & antique-gold text/icons for dark
  /// espresso poster surfaces.
  final bool onEspresso;

  /// When true, normalizes all displayed numerals to Western ASCII `0–9`.
  final bool westernDigits;
  const ProgramDetails(this.program,
      {super.key,
      this.showVenue = true,
      this.parallelText = '',
      this.parallelThen = const [],
      this.onEspresso = false,
      this.westernDigits = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = program;
    if (p.isEmpty && parallelText.isEmpty && parallelThen.isEmpty) return const SizedBox.shrink();
    String fmt(String s) => westernDigits ? toWesternDigits(s) : s;
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final speaker = fmt(context.pick(p.speakerAr, p.speakerEn));
    final topic = fmt(context.pick(p.topicAr, p.topicEn));
    final choir = fmt(context.pick(p.choirAr, p.choirEn));
    final venue = showVenue ? fmt(venueLabel(context, opts, p.venue)) : '';
    final audience = fmt(audienceLabel(context, opts, p.audience));
    final parallel = fmt(parallelText);
    final label = fmt(context.pick(p.attachmentLabelAr, p.attachmentLabelEn));
    final pal = context.pal;
    final primary = pal.primary;
    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    final lineStyle = onEspresso ? TextStyle(color: poster.espressoMuted, height: 1.4) : null;
    final iconColor = onEspresso ? goldInk : null;
    Widget espressoMetaPill(String text, IconData icon) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: espressoTintSurface(pal),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: poster.gold.withValues(alpha: 0.42)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(child: Icon(icon, size: 14, color: goldInk)),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: poster.espressoInk, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ],
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (venue.isNotEmpty || audience.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            if (venue.isNotEmpty)
              onEspresso
                  ? espressoMetaPill(venue, Icons.place_outlined)
                  : Pill(venue, icon: Icons.place_outlined, color: primary),
            if (audience.isNotEmpty)
              onEspresso
                  ? espressoMetaPill(audience, Icons.groups_outlined)
                  : Pill(audience, icon: Icons.groups_outlined, color: pal.goldText),
          ]),
        ),
      if (speaker.isNotEmpty)
        IconLine(Icons.record_voice_over_outlined, '${context.tr('speakerLabel')}: $speaker',
            style: lineStyle, iconColor: iconColor),
      if (topic.isNotEmpty)
        IconLine(Icons.menu_book_outlined, '${context.tr('topicLabel')}: $topic',
            style: lineStyle, iconColor: iconColor),
      if (choir.isNotEmpty)
        IconLine(Icons.music_note_outlined, '${context.tr('choirLabel')}: $choir',
            style: lineStyle, iconColor: iconColor),
      if (parallel.isNotEmpty)
        IconLine(Icons.call_split_rounded, context.tr('parallelAt', {'v': parallel}),
            style: lineStyle, iconColor: iconColor),
      for (final (i, t) in parallelThen.indexed)
        IconLine(Icons.call_split_rounded, fmt(t), key: Key('parallelThen$i'), style: lineStyle, iconColor: iconColor),
      if (p.hasAttachment)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: OutlinedButton.icon(
            key: const Key('programPdf'),
            onPressed: () => openUrl(p.attachmentUrl),
            style: onEspresso
                ? OutlinedButton.styleFrom(
                    backgroundColor: espressoTintSurface(pal, 0.14),
                    foregroundColor: poster.espressoInk,
                    side: BorderSide(color: poster.gold.withValues(alpha: 0.5)),
                  )
                : null,
            icon: Icon(Icons.picture_as_pdf_outlined, size: 18, color: onEspresso ? goldInk : null),
            label: Text(label.isNotEmpty ? label : context.tr('programPdf')),
          ),
        ),
    ]);
  }
}

/// «وبعدها ٠٧:٠٠ ص: القداس الإلهي (صباح الأحد) — الكنيسة الكبرى (عام)»: a
/// parallel service that starts later than the one shown, named with its own
/// start time [time] (already formatted), so the card does not call it «في
/// نفس الوقت» (ADR-053, sims r2 P2 O-a).
String parallelThenLine(BuildContext context, ProgramOptions opts, Liturgy o, String time) {
  final audience = audienceLabel(context, opts, o.program.audience);
  final v = [serviceWithPlace(context, opts, o), if (audience.isNotEmpty) '($audience)'].join(' ');
  return context.tr('parallelThen', {'t': time, 'v': v});
}

/// "Lower hall (Youth) 19:00" for each parallel service (ADR-041), joined
/// with the Arabic list comma «، » (", " in English). Kept on purpose
/// (ADR-050, issue 20): «،» is the correct Arabic list separator; «•»
/// already separates the day and the time in the pills.
String parallelSummary(BuildContext context, ProgramOptions opts, List<Liturgy> others) => [
      for (final o in others)
        [
          // An unknown venue key falls back to the free-text place (CodeRabbit).
          if (o.program.venue.isNotEmpty ? venueLabel(context, opts, o.program.venue) : '' case final v when v.isNotEmpty)
            v
          else
            context.pick(o.placeAr, o.placeEn),
          if (audienceLabel(context, opts, o.program.audience) case final a when a.isNotEmpty) '($a)',
        ].where((s) => s.isNotEmpty).join(' '),
    ].where((s) => s.isNotEmpty).join(context.isAr ? '، ' : ', ');
