import 'package:material_ui/material_ui.dart';

/// Feathers a full-bleed hero layer into the page: fully opaque at the top,
/// dissolving to the canvas background at the bottom edge with zero
/// `ShaderMask` `saveLayer`, so there is no hard line where the hero ends.
/// [cssMask] is the matching ramp for the web `<video>`.
class BottomFeather extends StatelessWidget {
  final Widget child;
  const BottomFeather({super.key, required this.child});

  /// Where the dissolve starts (fraction of the height).
  static const start = 0.62;

  /// A smoothstep ramp sampled at 11 stops: no slope break where it starts or
  /// ends, so the eye sees no line there (a linear ramp reads as an edge).
  static final List<double> stops = [
    0.0,
    for (var i = 0; i <= 10; i++) start + (1 - start) * i / 10,
  ];
  static final List<double> alphas = [
    1.0,
    for (var i = 0; i <= 10; i++) _ease(i / 10),
  ];
  static double _ease(double t) => double.parse((1 - t * t * (3 - 2 * t)).toStringAsFixed(3));

  static String get cssMask {
    final parts = [
      for (var i = 0; i < stops.length; i++) 'rgba(0,0,0,${alphas[i]}) ${(stops[i] * 100).toStringAsFixed(1)}%',
    ];
    return 'linear-gradient(to bottom, ${parts.join(', ')})';
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('heroFeather'),
                decoration: BoxDecoration(
                  gradient: bottomFadeScrimGradient(Theme.of(context).scaffoldBackgroundColor),
                ),
              ),
            ),
          ),
        ],
      );
}

double _sampleStops(List<double> values, List<double> stops, double t) {
  if (t <= stops.first) return values.first;
  if (t >= stops.last) return values.last;
  for (var i = 1; i < stops.length; i++) {
    final s0 = stops[i - 1];
    final s1 = stops[i];
    if (t <= s1) {
      final span = s1 - s0;
      final local = span <= 0 ? 0.0 : (t - s0) / span;
      return values[i - 1] + (values[i] - values[i - 1]) * local;
    }
  }
  return values.last;
}

Color _sampleGradientColor(List<Color> colors, List<double> stops, double t) {
  if (t <= stops.first) return colors.first;
  if (t >= stops.last) return colors.last;
  for (var i = 1; i < stops.length; i++) {
    final s0 = stops[i - 1];
    final s1 = stops[i];
    if (t <= s1) {
      final span = s1 - s0;
      final local = span <= 0 ? 0.0 : (t - s0) / span;
      return Color.lerp(colors[i - 1], colors[i], local) ?? colors[i];
    }
  }
  return colors.last;
}

/// Folds [BottomFeather]'s smoothstep alpha dissolve directly into a vertical
/// [LinearGradient] color/stop pair so tint overlays render in one pass with
/// zero `ShaderMask` `saveLayer`. Always ends at stop `1.0` with `0.0` alpha.
({List<Color> colors, List<double> stops}) foldBottomFeatherIntoGradient(
  List<Color> colors,
  List<double> stops,
) {
  assert(colors.length == stops.length && colors.isNotEmpty);
  final merged = <double>{
    0.0,
    1.0,
    for (final s in stops) s.clamp(0.0, 1.0),
    for (final s in BottomFeather.stops) s.clamp(0.0, 1.0),
  }.toList()
    ..sort();
  final outColors = <Color>[
    for (final s in merged)
      () {
        final base = _sampleGradientColor(colors, stops, s);
        final featherAlpha = _sampleStops(BottomFeather.alphas, BottomFeather.stops, s);
        return base.withValues(alpha: (base.a * featherAlpha).clamp(0.0, 1.0));
      }(),
  ];
  return (colors: outColors, stops: merged);
}

/// Builds a vertical [LinearGradient] that overlays [canvasColor] using the
/// inverse of [BottomFeather.alphas] (`1.0 - alpha`) across
/// [BottomFeather.stops], so a `DecoratedBox` over a hero dissolves cleanly
/// into the page canvas with zero `ShaderMask` `saveLayer`.
LinearGradient bottomFadeScrimGradient(Color canvasColor) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (final a in BottomFeather.alphas)
          canvasColor.withValues(alpha: (1.0 - a).clamp(0.0, 1.0)),
      ],
      stops: BottomFeather.stops,
    );

/// Single folded vertical gradient combining subtle golden-hour warmth, a soft
/// espresso top scrim for heading contrast, and the smoothstep parchment/ivory
/// mist bottom dissolve into [canvasColor] (zero `ShaderMask` `saveLayer`).
LinearGradient goldenHourHeroOverlayGradient({
  required Color canvasColor,
  required Color warmthColor,
  required Color espressoColor,
  bool dark = false,
  bool fadeBottom = true,
}) {
  final topGlowAlpha = dark ? 0.06 : 0.14;
  final scrimAlpha = dark ? 0.22 : 0.08;
  final colors = <Color>[
    warmthColor.withValues(alpha: topGlowAlpha),
    espressoColor.withValues(alpha: scrimAlpha),
    canvasColor.withValues(alpha: 0.0),
  ];
  final stops = <double>[0.0, 0.24, 0.54];
  if (fadeBottom) {
    for (var i = 1; i < BottomFeather.stops.length; i++) {
      stops.add(BottomFeather.stops[i]);
      colors.add(canvasColor.withValues(alpha: (1.0 - BottomFeather.alphas[i]).clamp(0.0, 1.0)));
    }
  } else {
    stops.add(1.0);
    colors.add(canvasColor.withValues(alpha: 0.0));
  }
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: colors,
    stops: stops,
  );
}
