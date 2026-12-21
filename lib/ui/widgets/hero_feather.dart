import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Feathers a full-bleed hero layer into the page: fully opaque at the top,
/// dissolving to transparent at the bottom edge, so the page backdrop shows
/// through and there is no line where the hero ends. [cssMask] is the same
/// ramp for the web `<video>` (a platform view cannot take a ShaderMask).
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

  static Shader shader(Rect r) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [for (final a in alphas) Color.fromRGBO(0, 0, 0, a)],
        stops: stops,
      ).createShader(r);

  // The mask rect is the layer's (fractional) size; on the web the last,
  // partially covered device row escapes it and shows unmasked as a thin dark
  // line. The feather is ~0 there anyway, so trim the last 2 px.
  @override
  Widget build(BuildContext context) => ClipRect(
        clipper: const _TrimBottom(2),
        child: ShaderMask(key: const Key('heroFeather'), blendMode: BlendMode.dstIn, shaderCallback: shader, child: child),
      );
}

class _TrimBottom extends CustomClipper<Rect> {
  final double px;
  const _TrimBottom(this.px);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width, size.height > px ? size.height - px : 0);

  @override
  bool shouldReclip(_TrimBottom old) => old.px != px;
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

/// Single folded golden-hour poster backdrop gradient (UI-2): deep espresso
/// top (`#3B2416`) for crisp title contrast, warm amber-gold glow framing the
/// church domes, and soft ivory/parchment mist at the bottom — folded with
/// any active occasion [OccasionColors.heroTint] in one pass (zero extra layers
/// or seasonal bitmaps).
LinearGradient heroGoldenPosterGradient(
  OccasionColors pal, {
  bool includeSeasonTint = true,
}) {
  final poster = pal.poster;
  final baseStops = const [0.0, 0.38, 0.66, 0.86, 1.0];
  final baseColors = [
    poster.espressoSurface,
    Color.lerp(poster.espressoSurface, poster.maroonSurface, 0.65)!,
    Color.lerp(poster.maroonSurface, poster.gold, pal.dark ? 0.14 : 0.36)!,
    Color.lerp(poster.glow, poster.mist, 0.68)!,
    pal.background,
  ];
  final tint = includeSeasonTint ? pal.heroTint : null;
  if (tint == null) {
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: baseColors,
      stops: baseStops,
    );
  }
  final tintStops = pal.heroTintStops;
  final blended = <Color>[
    for (var i = 0; i < baseStops.length; i++)
      () {
        final overlay = _sampleGradientColor(tint, tintStops, baseStops[i]);
        final clamped = overlay.withValues(alpha: (overlay.a * 0.6).clamp(0.0, 1.0));
        return Color.alphaBlend(clamped, baseColors[i]);
      }(),
  ];
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: blended,
    stops: baseStops,
  );
}

/// Tiny static cached bezier mist arc framing the base of the Home hero so the
/// transparent church dissolves softly into warm ivory cloud/fog (`shouldRepaint => false`,
/// zero `ShaderMask`, zero `MaskFilter.blur`).
class HeroMistArcPainter extends CustomPainter {
  final Color mistColor;
  Size? _cachedSize;
  Path? _cachedPath;

  HeroMistArcPainter({required this.mistColor});

  Path _pathFor(Size size) {
    if (_cachedSize == size && _cachedPath != null) return _cachedPath!;
    final w = size.width;
    final h = size.height;
    final p = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.54)
      ..cubicTo(w * 0.24, h * 0.18, w * 0.44, h * 0.48, w * 0.66, h * 0.28)
      ..cubicTo(w * 0.82, h * 0.14, w * 0.92, h * 0.38, w, h * 0.44)
      ..lineTo(w, h)
      ..close();
    _cachedSize = size;
    _cachedPath = p;
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          mistColor.withValues(alpha: 0.0),
          mistColor.withValues(alpha: 0.55),
          mistColor,
        ],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawPath(_pathFor(size), paint);
  }

  @override
  bool shouldRepaint(covariant HeroMistArcPainter oldDelegate) => false;
}
