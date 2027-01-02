// Unified Coptic parish poster widget library (UI-1).
//
// Strict one-way import DAG: imports ONLY Material UI, core theme tokens, and
// domain occasion_theme (zero admin, pages, state, providers, or seasonsProvider)
// so both public pages and deferred /admin chunks can consume it with zero
// bundle leakage.
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/occasion_theme.dart' show kBlack, mixColor;

const String _kLri = '\u2066';
const String _kPdi = '\u2069';

/// Isolates a numeric/date/LTR token with Unicode LRI/PDI markers so dates and
/// times never scramble inside Arabic RTL text.
String posterIsolateBidi(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith(_kLri) && trimmed.endsWith(_kPdi)) return trimmed;
  return '$_kLri$trimmed$_kPdi';
}

/// Computes a DPR-aware decode width cap for a circular seal slot so the image
/// decoder never allocates a bitmap larger than the painted medallion or its
/// intrinsic width cap.
int posterSealCacheWidth(
  BuildContext context,
  double logicalSize, {
  int maxIntrinsicWidth = 512,
}) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final cap = maxIntrinsicWidth <= 0 ? 1 : maxIntrinsicWidth;
  final px = (logicalSize * dpr).round();
  if (px <= 0) return 1;
  return px > cap ? cap : px;
}

/// Surface tone for poster cards and state boxes.
enum PosterSurfaceVariant { parchment, espresso }

/// Zero-bloat interactive focus ring wrapper (WCAG 2.4.7 / 2.4.13) modeled on
/// `SealTabHomeLink`. Paints a high-contrast foreground [DecoratedBox] border
/// only while keyboard-focused, with zero `BackdropFilter`, `ShaderMask`,
/// `saveLayer`, or extra shadows.
class FocusRingInkWell extends StatefulWidget {
  final Key? inkWellKey;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;
  final Color? focusBorderColor;
  final double focusBorderWidth;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool canRequestFocus;
  final bool excludeFromSemantics;
  final MouseCursor? mouseCursor;
  final Color? splashColor;
  final Color? highlightColor;
  final Color? hoverColor;
  final Widget child;

  const FocusRingInkWell({
    super.key,
    this.inkWellKey,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.borderRadius,
    this.customBorder,
    this.focusBorderColor,
    this.focusBorderWidth = 2.5,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.excludeFromSemantics = false,
    this.mouseCursor,
    this.splashColor,
    this.highlightColor,
    this.hoverColor,
    required this.child,
  });

  @override
  State<FocusRingInkWell> createState() => _FocusRingInkWellState();
}

class _FocusRingInkWellState extends State<FocusRingInkWell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.focusBorderColor ?? context.pal.primary;
    final isCircle = widget.customBorder is CircleBorder;
    final showRing = _focused && widget.canRequestFocus;
    return InkWell(
      key: widget.inkWellKey,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.canRequestFocus,
      excludeFromSemantics: widget.excludeFromSemantics,
      mouseCursor: widget.mouseCursor,
      splashColor: widget.splashColor,
      highlightColor: widget.highlightColor,
      hoverColor: widget.hoverColor,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onSecondaryTap: widget.onSecondaryTap,
      borderRadius: widget.customBorder == null ? widget.borderRadius : null,
      customBorder: widget.customBorder,
      onFocusChange: (focused) {
        if (mounted && _focused != focused) setState(() => _focused = focused);
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle ? null : widget.borderRadius,
          border: showRing ? Border.all(color: color, width: widget.focusBorderWidth) : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// 1. Unified poster surface card: warm parchment or translucent deep-brown
/// espresso (~92% alpha) with cream ink, 18px radius, and 1px antique-gold
/// hairline border. Never uses BackdropFilter, ShaderMask, or Opacity layers.
class PosterSurfaceCard extends StatefulWidget {
  final Widget child;
  final PosterSurfaceVariant variant;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final bool elevated;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Clip clipBehavior;

  const PosterSurfaceCard({
    super.key,
    required this.child,
    this.variant = PosterSurfaceVariant.parchment,
    this.padding = const EdgeInsets.all(Space.posterCard),
    this.margin,
    this.radius = kPosterRadius,
    this.elevated = true,
    this.onTap,
    this.semanticLabel,
    this.clipBehavior = Clip.antiAlias,
  });

  @override
  State<PosterSurfaceCard> createState() => _PosterSurfaceCardState();
}

class _PosterSurfaceCardState extends State<PosterSurfaceCard> {
  static const Duration _hoverDuration = Duration(milliseconds: 150);

  final GlobalKey _contentKey = GlobalKey();
  bool _hovered = false;

  @override
  void didUpdateWidget(covariant PosterSurfaceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && _hovered) _hovered = false;
  }

  void _setHovered(bool value) {
    if (_hovered != value) setState(() => _hovered = value);
  }

  Color _borderColor(OccasionColors pal, bool isEspresso, bool hovered) {
    final poster = pal.poster;
    if (isEspresso) return poster.gold.withValues(alpha: hovered ? 0.80 : 0.42);
    if (pal.dark) {
      return hovered ? poster.gold.withValues(alpha: 0.72) : pal.controlBorder.withValues(alpha: 0.65);
    }
    return poster.goldBorder.withValues(alpha: hovered ? 0.72 : 0.32);
  }

  List<BoxShadow>? _cardShadows(OccasionColors pal, bool isEspresso, bool hovered) {
    if (widget.elevated) {
      return <BoxShadow>[
        BoxShadow(
          color: pal.shadow(hovered ? (isEspresso ? 0.30 : 0.18) : (isEspresso ? 0.22 : 0.12)),
          blurRadius: hovered ? 24 : 20,
          offset: Offset(0, hovered ? 10 : 8),
          spreadRadius: -6,
        ),
      ];
    }
    if (!hovered) return null;
    return <BoxShadow>[
      BoxShadow(
        color: pal.shadow(isEspresso ? 0.20 : 0.10),
        blurRadius: 16,
        offset: const Offset(0, 6),
        spreadRadius: -6,
      ),
    ];
  }

  LinearGradient _surfaceGradient(OccasionColors pal, bool isEspresso) {
    final poster = pal.poster;
    if (isEspresso) {
      final deepEspresso = Color(mixColor(poster.espressoSurface.toARGB32(), kBlack, 0.12));
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          poster.maroonSurface.withValues(alpha: poster.espressoTranslucent.a),
          deepEspresso.withValues(alpha: 0.96),
        ],
        stops: const [0.0, 1.0],
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        poster.mist.withValues(alpha: 0.96),
        poster.parchmentTranslucent,
        Color.alphaBlend(poster.gold.withValues(alpha: 0.06), poster.parchmentSurface).withValues(alpha: 0.90),
      ],
      stops: const [0.0, 0.52, 1.0],
    );
  }

  Widget _buildCardBox(
    BoxDecoration decoration,
    Widget child,
    Duration animDuration,
  ) {
    if (widget.onTap != null && animDuration > Duration.zero) {
      return AnimatedContainer(
        duration: animDuration,
        curve: Curves.easeOut,
        margin: widget.margin,
        clipBehavior: widget.clipBehavior,
        decoration: decoration,
        child: child,
      );
    }
    return Container(
      margin: widget.margin,
      clipBehavior: widget.clipBehavior,
      decoration: decoration,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final isEspresso = widget.variant == PosterSurfaceVariant.espresso;
    final hovered = widget.onTap != null && _hovered;
    final bg = isEspresso ? poster.espressoTranslucent : poster.parchmentTranslucent;
    final fg = isEspresso ? poster.espressoInk : poster.parchmentInk;
    final borderRadius = BorderRadius.circular(widget.radius);
    final animDuration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : _hoverDuration;

    Widget content = Padding(
      padding: widget.padding,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg),
        child: IconTheme.merge(
          data: IconThemeData(color: fg),
          child: widget.child,
        ),
      ),
    );

    if (widget.onTap != null) {
      content = ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Material(
          type: MaterialType.transparency,
          child: FocusRingInkWell(
            onTap: widget.onTap,
            borderRadius: borderRadius,
            focusBorderColor: isEspresso ? poster.espressoInk : pal.primary,
            child: content,
          ),
        ),
      );
    }

    final decoration = BoxDecoration(
      color: bg,
      gradient: _surfaceGradient(pal, isEspresso),
      borderRadius: borderRadius,
      border: Border.all(color: _borderColor(pal, isEspresso, hovered), width: kPosterBorderWidth),
      boxShadow: _cardShadows(pal, isEspresso, hovered),
    );

    final paintedContent = CustomPaint(
      key: _contentKey,
      foregroundPainter: _PosterCardEdgePainter(
        topGlowColor: isEspresso ? poster.gold : poster.mist,
        goldColor: poster.gold,
        goldDeepColor: poster.goldDeep,
        isEspresso: isEspresso,
      ),
      child: content,
    );

    Widget box = _buildCardBox(decoration, paintedContent, animDuration);

    if (widget.onTap != null) {
      box = MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: box,
      );
    }

    if (widget.semanticLabel != null && widget.semanticLabel!.isNotEmpty) {
      box = Semantics(label: widget.semanticLabel, button: widget.onTap != null, child: box);
    }
    return box;
  }
}

class _PosterCardEdgePainter extends CustomPainter {
  static const double _topGlowHeight = 18;
  static const double _goldRuleHeight = 1.5;
  static const List<double> _topGoldStops = [0.04, 0.5, 0.96];
  static const List<double> _bottomGoldStops = [0.08, 0.5, 0.92];

  final Color topGlowColor;
  final Color goldColor;
  final Color goldDeepColor;
  final bool isEspresso;

  const _PosterCardEdgePainter({
    required this.topGlowColor,
    required this.goldColor,
    required this.goldDeepColor,
    required this.isEspresso,
  });

  void _paintGradientRect(Canvas canvas, Rect rect, LinearGradient gradient) {
    if (rect.isEmpty) return;
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final topGlowHeight = size.height < _topGlowHeight ? size.height : _topGlowHeight;
    _paintGradientRect(
      canvas,
      Rect.fromLTWH(0, 0, size.width, topGlowHeight),
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          topGlowColor.withValues(alpha: isEspresso ? 0.10 : 0.32),
          topGlowColor.withValues(alpha: 0.0),
        ],
      ),
    );

    final topRuleHeight = size.height < _goldRuleHeight ? size.height : _goldRuleHeight;
    _paintGradientRect(
      canvas,
      Rect.fromLTWH(0, 0, size.width, topRuleHeight),
      LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          goldColor.withValues(alpha: 0.0),
          goldColor.withValues(alpha: isEspresso ? 0.52 : 0.40),
          goldColor.withValues(alpha: 0.0),
        ],
        stops: _topGoldStops,
      ),
    );

    final bottomTop = (size.height - _goldRuleHeight).clamp(0.0, size.height);
    _paintGradientRect(
      canvas,
      Rect.fromLTWH(0, bottomTop, size.width, size.height - bottomTop),
      LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          goldDeepColor.withValues(alpha: 0.0),
          goldDeepColor.withValues(alpha: isEspresso ? 0.34 : 0.24),
          goldDeepColor.withValues(alpha: 0.0),
        ],
        stops: _bottomGoldStops,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _PosterCardEdgePainter oldDelegate) =>
      oldDelegate.topGlowColor != topGlowColor ||
      oldDelegate.goldColor != goldColor ||
      oldDelegate.goldDeepColor != goldDeepColor ||
      oldDelegate.isEspresso != isEspresso;
}

/// 2. Poster section header: bundled Arabic display font (`Lalezar`) with an
/// optional calligraphic accent word (`Ruqaa`) and a thin antique-gold fade
/// underline rule rendered purely with CSS-like gradients (no bitmap images).
class PosterSectionHeader extends StatelessWidget {
  final String title;
  final String? accent;
  final String? subtitle;
  final Widget? trailing;
  final double titleSize;
  final TextAlign textAlign;
  final bool onEspresso;

  const PosterSectionHeader({
    super.key,
    required this.title,
    this.accent,
    this.subtitle,
    this.trailing,
    this.titleSize = 26,
    this.textAlign = TextAlign.start,
    this.onEspresso = false,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final centered = textAlign == TextAlign.center;
    final cross = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final titleColor = onEspresso ? poster.espressoInk : pal.primary;
    final subtitleColor = onEspresso ? poster.espressoMuted : poster.parchmentMuted;
    final accentColor = onEspresso ? poster.gold : pal.script;

    return Column(
      crossAxisAlignment: cross,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (accent != null && accent!.isNotEmpty) ...[
          ExcludeSemantics(
            child: Text(
              accent!,
              textAlign: textAlign,
              style: AppFonts.script(size: titleSize * 0.65, color: accentColor),
            ),
          ),
          const SizedBox(height: Space.xs),
        ],
        _buildTitleRow(titleColor, centered),
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: Space.xs),
          Text(
            subtitle!,
            textAlign: textAlign,
            style: TextStyle(fontSize: 14, color: subtitleColor, height: 1.5),
          ),
        ],
        const SizedBox(height: Space.s),
        _GoldFadeRule(centered: centered, gold: poster.gold, goldDeep: poster.goldDeep),
        if (centered && trailing != null) ...[
          const SizedBox(height: Space.s),
          trailing!,
        ],
      ],
    );
  }

  Widget _buildTitleRow(Color titleColor, bool centered) {
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        textAlign: textAlign,
        style: AppFonts.heading(size: titleSize, color: titleColor, height: 1.25),
      ),
    );
    if (trailing == null || centered) return heading;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.s,
      runSpacing: Space.s,
      children: [heading, trailing!],
    );
  }
}

class _GoldFadeRule extends StatelessWidget {
  final bool centered;
  final Color gold;
  final Color goldDeep;

  const _GoldFadeRule({
    required this.centered,
    required this.gold,
    required this.goldDeep,
  });

  @override
  Widget build(BuildContext context) {
    final fadeZero = gold.withValues(alpha: 0.0);
    final colors = centered
        ? [fadeZero, goldDeep.withValues(alpha: 0.45), gold.withValues(alpha: 0.85), goldDeep.withValues(alpha: 0.45), fadeZero]
        : [goldDeep.withValues(alpha: 0.75), gold.withValues(alpha: 0.85), gold.withValues(alpha: 0.30), fadeZero];
    final stops = centered ? const [0.0, 0.24, 0.5, 0.76, 1.0] : const [0.0, 0.35, 0.72, 1.0];
    final rule = SizedBox(
      height: 2,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.centerStart,
            end: AlignmentDirectional.centerEnd,
            colors: colors,
            stops: stops,
          ),
        ),
      ),
    );
    return ExcludeSemantics(
      child: centered
          ? ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: rule)
          : rule,
    );
  }
}

/// 3. Poster date tab: dark-brown espresso when selected, warm parchment when
/// unselected, antique-gold active border, BiDi-isolated date string, and
/// guaranteed minimum 48x48 touch target.
class PosterDateTab extends StatelessWidget {
  final String label;
  final String? secondaryLabel;
  final bool selected;
  final VoidCallback? onTap;
  final bool isolateBidi;
  final String? semanticLabel;

  const PosterDateTab({
    super.key,
    required this.label,
    this.secondaryLabel,
    required this.selected,
    this.onTap,
    this.isolateBidi = true,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final poster = context.pal.poster;
    final bg = selected ? poster.espressoSurface : poster.parchmentSurface;
    final fg = selected ? poster.espressoInk : poster.parchmentInk;
    final subFg = selected ? poster.espressoMuted : poster.parchmentMuted;
    final borderColor = selected ? poster.activeTabBorder : poster.goldBorder.withValues(alpha: 0.55);
    final borderWidth = selected ? 1.5 : kPosterBorderWidth;
    final displayLabel = isolateBidi ? posterIsolateBidi(label) : label;
    final borderRadius = BorderRadius.circular(kPosterRadius);

    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel ?? (secondaryLabel == null ? label : '$label $secondaryLabel'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: FocusRingInkWell(
              onTap: onTap,
              borderRadius: borderRadius,
              focusBorderColor: selected ? poster.espressoInk : context.pal.primary,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      displayLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                    if (secondaryLabel != null && secondaryLabel!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondaryLabel!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: subFg,
                          fontWeight: FontWeight.w500,
                          fontSize: 12.5,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 3b. Unified poster filter pill: warm parchment surface with antique-gold
/// border when unselected, deep espresso surface with cream ink and active gold
/// border when selected, optional leading icon, keyboard focus ring, guaranteed
/// minimum 48x48dp visible touch target, and no Material checkmark overlay.
class PosterFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool isolateBidi;
  final String? semanticLabel;

  const PosterFilterPill({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.icon,
    this.isolateBidi = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final poster = context.pal.poster;
    final bg = selected ? poster.espressoSurface : poster.parchmentSurface;
    final fg = selected ? poster.espressoInk : poster.parchmentInk;
    final borderColor = selected ? poster.activeTabBorder : poster.goldBorder.withValues(alpha: 0.55);
    final borderWidth = selected ? 1.5 : kPosterBorderWidth;
    final displayLabel = isolateBidi ? posterIsolateBidi(label) : label;
    final borderRadius = BorderRadius.circular(kPosterRadius);

    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel ?? label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: FocusRingInkWell(
              onTap: onTap,
              borderRadius: borderRadius,
              focusBorderColor: selected ? poster.espressoInk : context.pal.primary,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      ExcludeSemantics(child: Icon(icon, size: 18, color: fg)),
                      const SizedBox(width: Space.xs + 2),
                    ],
                    Flexible(
                      child: ExcludeSemantics(
                        child: Text(
                          displayLabel,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: fg,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _PosterStateKind { loading, empty, error }

/// 4. Unified poster state card with `.loading`, `.empty`, and `.error` named
/// constructors. `.loading` renders a fixed-geometry static skeleton (respects
/// reduced motion with zero heavy animations); `.empty` and `.error` include
/// calm iconography, guidance copy, and optional 48x48 action/retry buttons.
class PosterStateCard extends StatelessWidget {
  final _PosterStateKind _kind;
  final String? title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? actions;
  final bool liveRegion;
  final int lineCount;
  final double? skeletonHeight;
  final PosterSurfaceVariant variant;
  final String? semanticLabel;

  const PosterStateCard.loading({
    super.key,
    this.lineCount = 3,
    this.skeletonHeight,
    this.variant = PosterSurfaceVariant.parchment,
    this.semanticLabel,
  })  : _kind = _PosterStateKind.loading,
        title = null,
        message = null,
        icon = null,
        actionLabel = null,
        onAction = null,
        actions = null,
        liveRegion = false;

  const PosterStateCard.empty({
    super.key,
    required String this.message,
    this.title,
    this.icon = Icons.event_note_outlined,
    this.actionLabel,
    this.onAction,
    this.actions,
    this.liveRegion = false,
    this.variant = PosterSurfaceVariant.parchment,
    this.semanticLabel,
  })  : _kind = _PosterStateKind.empty,
        lineCount = 0,
        skeletonHeight = null;

  const PosterStateCard.error({
    super.key,
    required String this.message,
    this.title,
    this.icon = Icons.error_outline_rounded,
    String? retryLabel,
    VoidCallback? onRetry,
    this.actions,
    this.liveRegion = false,
    this.variant = PosterSurfaceVariant.parchment,
    this.semanticLabel,
  })  : _kind = _PosterStateKind.error,
        actionLabel = retryLabel,
        onAction = onRetry,
        lineCount = 0,
        skeletonHeight = null;

  @override
  Widget build(BuildContext context) {
    return switch (_kind) {
      _PosterStateKind.loading => _buildLoading(context),
      _PosterStateKind.empty => _buildFeedback(context, isError: false),
      _PosterStateKind.error => _buildFeedback(context, isError: true),
    };
  }

  Widget _buildLoading(BuildContext context) {
    final poster = context.pal.poster;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final barColor = variant == PosterSurfaceVariant.espresso
        ? poster.espressoInk.withValues(alpha: reducedMotion ? 0.14 : 0.18)
        : poster.skeletonFill;
    final count = lineCount < 1 ? 1 : lineCount;
    const widths = [0.62, 1.0, 0.84, 0.74];

    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(height: Space.m),
          FractionallySizedBox(
            widthFactor: widths[i % widths.length],
            child: SizedBox(
              height: i == 0 ? 18 : 13,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        ],
      ],
    );

    if (skeletonHeight != null) {
      body = SizedBox(height: skeletonHeight, child: body);
    }

    final isEn = (Localizations.maybeLocaleOf(context)?.languageCode ??
            (Directionality.maybeOf(context) == TextDirection.ltr ? 'en' : 'ar')) ==
        'en';

    return Semantics(
      label: semanticLabel ?? (isEn ? 'Loading…' : 'جارٍ التحميل'),
      child: PosterSurfaceCard(
        variant: variant,
        child: ExcludeSemantics(child: body),
      ),
    );
  }

  Widget _buildFeedback(BuildContext context, {required bool isError}) {
    final pal = context.pal;
    final poster = pal.poster;
    final isEspresso = variant == PosterSurfaceVariant.espresso;
    final bodyFg = isEspresso ? poster.espressoInk : poster.parchmentInk;
    final mutedFg = isEspresso ? poster.espressoMuted : poster.parchmentMuted;
    final accentIcon = isError
        ? (isEspresso ? poster.espressoInk : pal.alert)
        : (isEspresso ? poster.gold : pal.primary);
    final iconBg = isEspresso
        ? poster.gold.withValues(alpha: 0.16)
        : (isError ? pal.alertGround : poster.gold.withValues(alpha: 0.14));

    return PosterSurfaceCard(
      variant: variant,
      semanticLabel: semanticLabel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: iconBg,
                border: Border.all(
                  color: isError ? pal.errorBorder.withValues(alpha: 0.55) : poster.goldBorder.withValues(alpha: 0.55),
                  width: kPosterBorderWidth,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(icon ?? Icons.info_outline_rounded, size: 24, color: accentIcon),
            ),
          ),
          if (title != null && title!.isNotEmpty) ...[
            const SizedBox(height: Space.m),
            Text(
              title!,
              textAlign: TextAlign.center,
              style: AppFonts.heading(size: 20, color: bodyFg, height: 1.3),
            ),
          ],
          const SizedBox(height: Space.s),
          if (liveRegion)
            Semantics(
              liveRegion: true,
              child: Text(
                message ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14.5, color: title == null ? bodyFg : mutedFg, height: 1.55),
              ),
            )
          else
            Text(
              message ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14.5, color: title == null ? bodyFg : mutedFg, height: 1.55),
            ),
          if (actions != null) ...[
            const SizedBox(height: Space.l),
            actions!,
          ] else if (onAction != null && actionLabel != null && actionLabel!.isNotEmpty) ...[
            const SizedBox(height: Space.l),
            _StateActionButton(
              label: actionLabel!,
              onPressed: onAction!,
              isError: isError,
              onEspresso: isEspresso,
            ),
          ],
        ],
      ),
    );
  }
}

class _StateActionButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;
  final bool isError;
  final bool onEspresso;

  const _StateActionButton({
    required this.label,
    required this.onPressed,
    required this.isError,
    required this.onEspresso,
  });

  @override
  Widget build(BuildContext context) {
    final poster = context.pal.poster;
    final bg = onEspresso ? poster.parchmentSurface : poster.espressoSurface;
    final fg = onEspresso ? poster.parchmentInk : poster.espressoInk;

    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: Space.xl, vertical: Space.m),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kPosterRadius),
          side: BorderSide(
            color: isError ? context.pal.errorBorder : poster.gold,
            width: kPosterBorderWidth,
          ),
        ),
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}

/// Visual tone for [PosterStatusBadge].
enum PosterBadgeTone { gold, espresso, parchment, success, alert }

/// 5. Accessible status pill/badge aligned with the poster palette.
class PosterStatusBadge extends StatelessWidget {
  final String label;
  final IconData? icon;
  final PosterBadgeTone tone;
  final bool isolateBidi;

  const PosterStatusBadge({
    super.key,
    required this.label,
    this.icon,
    this.tone = PosterBadgeTone.gold,
    this.isolateBidi = false,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final (bg, fg, border) = _resolveColors(pal, poster);
    final displayText = isolateBidi ? posterIsolateBidi(label) : label;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs + 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: kPosterBorderWidth),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            ExcludeSemantics(child: Icon(icon, size: 15, color: fg)),
            const SizedBox(width: Space.xs + 2),
          ],
          Flexible(
            child: Text(
              displayText,
              style: TextStyle(
                color: fg,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  (Color bg, Color fg, Color border) _resolveColors(OccasionColors pal, PosterColors poster) {
    return switch (tone) {
      PosterBadgeTone.espresso => (poster.espressoSurface, poster.espressoInk, poster.gold),
      PosterBadgeTone.parchment => (
          poster.parchmentSurface,
          poster.parchmentInk,
          poster.goldBorder.withValues(alpha: 0.65),
        ),
      PosterBadgeTone.gold => (
          Color.alphaBlend(poster.gold.withValues(alpha: 0.2), poster.parchmentSurface),
          readableOn(pal.goldText, [
            Color.alphaBlend(poster.gold.withValues(alpha: 0.2), poster.parchmentSurface),
          ]),
          poster.goldBorder,
        ),
      PosterBadgeTone.success => (
          Color.alphaBlend(pal.success.withValues(alpha: 0.14), poster.parchmentSurface),
          readableOn(pal.success, [
            Color.alphaBlend(pal.success.withValues(alpha: 0.14), poster.parchmentSurface),
          ]),
          pal.success.withValues(alpha: 0.5),
        ),
      PosterBadgeTone.alert => (
          pal.alertGround,
          readableOn(pal.alert, [pal.alertGround]),
          pal.alert.withValues(alpha: 0.6),
        ),
    };
  }
}

/// 6. Circular parish seal medallion framed in an antique-gold ring, with
/// caller-provided [image] or [child] fallback, DPR-capped [slotCacheWidth]
/// decoding via [ResizeImage.resizeIfNeeded], and [ExcludeSemantics] when
/// decorative. Contains zero hardcoded image paths or asset loaders.
class PosterSealMedallion extends StatelessWidget {
  final double size;
  final ImageProvider? image;
  final int? slotCacheWidth;
  final bool decorative;
  final String? semanticLabel;
  final Widget? child;

  const PosterSealMedallion({
    super.key,
    this.size = 64,
    this.image,
    this.slotCacheWidth,
    this.decorative = true,
    this.semanticLabel,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final ringWidth = (size * 0.04).clamp(1.5, 3.0);
    final cacheW = posterSealCacheWidth(
      context,
      size,
      maxIntrinsicWidth: slotCacheWidth ?? 512,
    );

    final Widget inner = child ??
        ColoredBox(
          color: poster.sealGround,
          child: image != null
              ? Image(
                  image: ResizeImage.resizeIfNeeded(cacheW, null, image!),
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                  semanticLabel: decorative ? '' : semanticLabel,
                )
              : Center(
                  child: Icon(
                    Icons.church_outlined,
                    size: size * 0.45,
                    color: poster.gold,
                  ),
                ),
        );

    final medallion = Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(ringWidth),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(
          colors: [poster.gold, poster.goldDeep, poster.gold, poster.goldDeep, poster.gold],
        ),
        boxShadow: [
          BoxShadow(color: pal.shadow(0.35), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      child: ClipOval(child: inner),
    );

    if (decorative) {
      return ExcludeSemantics(child: medallion);
    }
    return Semantics(
      image: true,
      label: semanticLabel,
      child: medallion,
    );
  }
}
