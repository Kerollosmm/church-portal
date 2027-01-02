import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../../core/content_ready.dart';
import '../../core/motion_env.dart';
import '../../core/theme.dart';
import '../../data/error_reporting.dart';
import 'a11y.dart';
import 'coptic_cross.dart';
import 'hero_ambient.dart' deferred as hero_dom;
import 'hero_ambient_spec.dart';
import 'hero_feather.dart';
import 'hero_motion_flag.dart';
import 'hero_video.dart' deferred as hero_clip;
import 'poster_system.dart';

export 'hero_feather.dart'
    show BottomFeather, bottomFadeScrimGradient, foldBottomFeatherIntoGradient, goldenHourHeroOverlayGradient;

/// "Golden hour" building blocks (docs/design/direction.md, ADR-022): the
/// warm backdrop, translucent panels, the hanging seal tab, poster headings,
/// pill ribbons, halo portraits, and the animated hero stage (Ken Burns, cloud
/// drift, light-ray shimmer, optional looping video) with scroll reveals.
///
/// Decorative art is AI-painted hero imagery (Gemini, Nov 2026). It never
/// replaces a real photo of a priest or a real icon.
class ArtAssets {
  ArtAssets._();
  static const heroWide = 'assets/art/hero_wide.webp'; // 1920 w, desktop hero / headers
  static const heroWideSmall = 'assets/art/hero_wide_sm.webp'; // 1024 w, tablets / footer
  static const heroTall = 'assets/art/hero_tall.webp'; // 900 w, phone hero
  static const nile = 'assets/art/nile.webp'; // Nile sunset band, saint pages
  static const clouds = 'assets/art/clouds.webp'; // gold haze texture (backdrop, drift)
  static const saintMoses = 'assets/art/saint_moses.webp'; // painted St Moses the Black
  static const saintMaximusDomadius = 'assets/art/saint_md.webp'; // painted Sts Maximus & Domadius
  // Muted 9 s loops of the owner-approved Gemini clip (hero v2, ADR-042):
  // the last second is cross-faded into the first so the native loop has no
  // seam (no audio): 1280x720 for tablets / desktops, 432x768 on the church
  // for phones. Posters are their first frames.
  static const heroVideo = 'assets/video/hero_clouds.mp4';
  static const heroPoster = 'assets/art/hero_poster.webp';
  static const heroPosterTall = 'assets/art/hero_poster_tall.webp';

  /// Intrinsic pixel width, so a decode size never upscales the bitmap.
  static int? pixelWidth(String asset) => switch (asset) {
        heroWide => 1920,
        heroWideSmall => 1024,
        heroTall => 900,
        nile => 1440,
        heroPoster => 1280,
        heroPosterTall => 432,
        clouds => 960,
        saintMoses => 720,
        saintMaximusDomadius => 720,
        _ => null,
      };

  /// Responsive hero artwork selection by logical viewport width (`800w` /
  /// `1000w` / `1200w` tiers).
  static String heroForWidth(double logicalWidth) {
    if (logicalWidth < 600) return heroTall;
    if (logicalWidth < 1100) return heroWideSmall;
    return heroWide;
  }

  /// Painted art for a patron saint id (decorative fallback when the saint
  /// has no uploaded icon), or null.
  static String? paintingForSaint(String id) => switch (id) {
        'moses-black' => saintMoses,
        'maximus-domadius' => saintMaximusDomadius,
        _ => null,
      };
}

/// OS reduced-motion or (off-web) a screen reader. On the web, Flutter sets
/// [MediaQueryData.disableAnimations] from `prefers-reduced-motion`, whereas
/// activating the semantics tree (`ensureSemantics()`) flips
/// [MediaQueryData.accessibleNavigation] to `true` for all visitors, so web
/// ignores [MediaQueryData.accessibleNavigation] here to keep desktop hero
/// motion alive (ADR-084).
bool reducedMotionRequested(MediaQueryData mq, {bool isWeb = kIsWeb}) =>
    mq.disableAnimations || (!isWeb && mq.accessibleNavigation);

/// Context-scoped equivalent of [reducedMotionRequested] that subscribes only
/// to [MediaQuery.disableAnimationsOf] (and [MediaQuery.accessibleNavigationOf]
/// off-web), avoiding full [MediaQuery.of] rebuilds on unrelated viewport changes.
bool reducedMotionOf(BuildContext context, {bool isWeb = kIsWeb}) =>
    MediaQuery.disableAnimationsOf(context) || (!isWeb && MediaQuery.accessibleNavigationOf(context));

/// Whether ambient (looping) motion may run here: not under `flutter test`,
/// not when the OS asks for reduced motion or a screen reader, and only when
/// the admin switch ([adminOn], `settings/features.heroMotion`) allows it.
bool ambientMotionOn(BuildContext context, {bool adminOn = true}) {
  if (!adminOn || MotionEnv.isTest || MotionEnv.saveData) return false;
  return !reducedMotionOf(context);
}

/// Whether HeroStage may run its ambient loops (Ken Burns, haze drift, ray shimmer).
/// Off on Android/iOS and on viewports under 600 px. A null [width] skips the
/// width cut. Desktop web at width >= 600 stays fully animated.
bool heroAmbientLoopAllowed({TargetPlatform? platform, double? width}) {
  final p = platform ?? defaultTargetPlatform;
  return p != TargetPlatform.android && p != TargetPlatform.iOS && (width == null || width >= 600);
}

/// True when reduced motion or a mobile platform/viewport should freeze ambient motion.
bool mobileMotionSuppressed(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  final platform = Theme.of(context).platform;
  return !ambientMotionOn(context) || !heroAmbientLoopAllowed(platform: platform, width: width);
}

/// Desktop web at width >= 600 may decode the clip. Phones never do, so the
/// video library stays unloaded and mobile web does not request the mp4.
bool heroVideoPlatformAllowed({
  bool? isWeb,
  TargetPlatform? platform,
  double? width,
}) =>
    (isWeb ?? ContentReady.isWeb) && heroAmbientLoopAllowed(platform: platform, width: width);

/// Still image under (or instead of) the clip. Phones use the existing poster
/// so the preloaded first frame stays on screen and the painting is not a
/// second download. Desktop with the video off keeps the painting.
String heroStillAsset({
  required String image,
  String? poster,
  required bool videoPlaying,
  required bool phoneLike,
}) {
  if (videoPlaying) return (poster != null && poster.isNotEmpty) ? poster : image;
  if (phoneLike && poster != null && poster.isNotEmpty) return poster;
  return image;
}

/// Maximum device pixel ratio used for hero and medallion decode caps.
const double kHeroMaxDpr = 2.0;

/// Decode width for [asset] at this screen, capped at DPR <= 2.0, or null when
/// the physical width is already at least the bitmap's intrinsic width.
int? heroCacheWidth(BuildContext context, String asset) =>
    slotCacheWidth(context, asset, MediaQuery.sizeOf(context).width, maxDpr: kHeroMaxDpr);

/// Decode width for [asset] inside a slot of [logicalWidth] dp, optionally
/// capped by [maxDpr], or null when physical width is already at least the
/// bitmap's intrinsic width.
int? slotCacheWidth(BuildContext context, String asset, double logicalWidth, {double? maxDpr}) {
  final cap = ArtAssets.pixelWidth(asset);
  if (cap == null) return null;
  final rawDpr = MediaQuery.devicePixelRatioOf(context);
  final dpr = maxDpr == null ? rawDpr : math.min(rawDpr, maxDpr);
  final px = (logicalWidth * dpr).round();
  if (px <= 0 || px >= cap) return null;
  return px;
}

/// Image provider for [HeroStage]'s still artwork, wrapped in [ResizeImage]
/// with [heroCacheWidth] so `precacheImage` and `Image.asset` hit the same
/// `ImageCache` entry without decoding a full-resolution duplicate (ADR-202).
ImageProvider heroStillImageProvider(BuildContext context, String asset) =>
    ResizeImage.resizeIfNeeded(heroCacheWidth(context, asset), null, AssetImage(asset));

/// Whether the hero video may load and play: ambient motion is on, the visitor
/// did not ask to save data, and [heroVideoPlatformAllowed] is true.
bool heroVideoAllowed(BuildContext context, {required bool adminOn}) {
  if (!ambientMotionOn(context, adminOn: adminOn) || MotionEnv.saveData) return false;
  return heroVideoPlatformAllowed(
    platform: Theme.of(context).platform,
    width: MediaQuery.sizeOf(context).width,
  );
}

/// The fixed warm backdrop behind every public page: cream wash over the gold
/// cloud texture. Decorative.
class WarmBackdrop extends StatelessWidget {
  const WarmBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final cacheW = heroCacheWidth(context, ArtAssets.clouds);
    final ImageProvider<Object> clouds = cacheW == null
        ? const AssetImage(ArtAssets.clouds)
        : ResizeImage(const AssetImage(ArtAssets.clouds), width: cacheW);
    return RepaintBoundary(
        child: ExcludeSemantics(
          child: DecoratedBox(
            key: const Key('warmBackdrop'),
            decoration: BoxDecoration(
              color: context.pal.background,
              image: DecorationImage(
                image: clouds,
                fit: BoxFit.cover,
                // Fainter (and greyed) on a dark scene (ADR-025).
                opacity: context.pal.textureOpacity,
                colorFilter: context.pal.artFilter,
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
  }
}

/// Translucent warm panel (the posters' content boxes) with soft rounded
/// corners. [sepia] is the deeper story-box tone.
class WarmPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool sepia;
  final double radius;
  const WarmPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.sepia = false,
    this.radius = kPanelRadius,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: sepia ? null : context.pal.panel,
          gradient: sepia
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [context.pal.sepiaTop, context.pal.sepiaBottom],
                )
              : null,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: sepia ? context.pal.sepiaEdge.withValues(alpha: 0.4) : context.pal.ornamentLine),
          boxShadow: context.pal.panelShadow,
        ),
        child: child,
      );
}

/// The maroon "tab" hanging from the top corner (as on the posters), holding
/// the parish seal. Follows the admin colour preset.
class SealTab extends StatelessWidget {
  final double width;
  final double height;
  final double? maxSealWidth;
  const SealTab({super.key, this.width = 88, this.height = 108, this.maxSealWidth});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final seal = width * 0.76;
    final decodeSeal = (maxSealWidth ?? width) * 0.76;
    return ExcludeSemantics(
      child: Container(
      key: const Key('sealTab'),
      width: width,
      height: height,
      decoration: BoxDecoration(
        // The theme's band colours (maroon tab; charcoal with a crimson edge
        // on Holy Week — ADR-043).
        gradient: pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
        border: pal.barEdge == null
            ? null
            : Border(
                left: BorderSide(color: pal.barEdge!.withValues(alpha: 0.45), width: 1.0),
                right: BorderSide(color: pal.barEdge!.withValues(alpha: 0.45), width: 1.0),
                bottom: BorderSide(color: pal.barEdge!.withValues(alpha: 0.45), width: 1.0)),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(width * 0.24)),
        boxShadow: [BoxShadow(color: pal.shadow(0.5), blurRadius: 18, offset: const Offset(0, 10), spreadRadius: -8)],
      ),
      alignment: Alignment.bottomCenter,
      padding: EdgeInsets.only(bottom: (height - seal) * 0.42),
      child: Container(
        width: seal,
        height: seal,
        // White seal on maroon: a thin gold ring and a soft shadow lift it.
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(colors: [
            pal.halo[0], pal.ornament, pal.halo[0], pal.ornament, //
            pal.halo[0],
          ]),
          boxShadow: [BoxShadow(color: pal.shadow(0.45), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: ClipOval(
          child: ColoredBox(
            // The seal artwork is drawn on white (palette-exempt: artwork ground).
            color: Colors.white, // palette-exempt: the seal's own white ground
            child: Image.asset(
              ChurchSeal.asset,
              fit: BoxFit.cover,
              cacheWidth: ChurchSeal.cacheWidthFor(context, decodeSeal),
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              semanticLabel: '',
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Poster heading: delegates to [PosterSectionHeader] with calligraphic accent
/// (`Ruqaa`), heavy display title (`Lalezar`), and antique-gold fade rule.
/// Preserves [title] and `Semantics(header: true)` for existing callers/tests.
class PosterHeading extends StatelessWidget {
  final String title;
  final String? accent;
  final double size;
  final TextAlign align;
  final bool glow;
  const PosterHeading(
    this.title, {
    super.key,
    this.accent,
    this.size = 40,
    this.align = TextAlign.center,
    this.glow = false,
  });

  @override
  Widget build(BuildContext context) => PosterSectionHeader(
        title: title,
        accent: accent,
        titleSize: size,
        textAlign: align,
      );
}

/// Pill-shaped title ribbon (sepia brown fading out at both ends, cream
/// text) — the posters' sub-title band.
class TitleRibbon extends StatelessWidget {
  final String text;
  final IconData? icon;
  const TitleRibbon(this.text, {super.key, this.icon});

  /// Solid middle of the Golden hour ribbon (cream text on it: checked in
  /// the contrast test). Every theme reads its own from `context.pal`.
  static const fill = Color(0xFF7A4530); // palette-exempt: Golden hour reference value (tests)
  static const textColor = Color(0xFFFFF3DC); // palette-exempt: Golden hour reference value (tests)

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final ink = pal.poster.parchmentInk;
    return TextScrim(
      opacity: pal.dark ? 0.68 : 0.80,
      bleed: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[ExcludeSemantics(child: Icon(icon, size: 16, color: ink)), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 15, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Round portrait in a glowing gold halo (the posters' sun disc). [child] is
/// the real icon / photo; without one, pass a painting or a drawn cross.
class HaloPortrait extends StatelessWidget {
  final double size;
  final Widget child;
  const HaloPortrait({super.key, required this.size, required this.child});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.035),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          // Gold halo; greyed on Holy Week (ADR-043).
          gradient: RadialGradient(colors: context.pal.halo, stops: const [0, 0.62, 1]),
          boxShadow: [
            BoxShadow(color: context.pal.halo[0].withValues(alpha: 0.35), spreadRadius: size * 0.045),
            BoxShadow(color: context.pal.halo[2].withValues(alpha: 0.5), blurRadius: size * 0.2, offset: Offset(0, size * 0.04)),
          ],
        ),
        child: ClipOval(child: SizedBox.expand(child: child)),
      );
}

/// Halo fill when there is no image: a cream disc with the drawn Coptic cross.
class HaloCrossFill extends StatelessWidget {
  const HaloCrossFill({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: ColoredBox(
          color: context.pal.background,
          child: Center(
            child: FractionallySizedBox(
              widthFactor: 0.46,
              child: AspectRatio(aspectRatio: 1, child: CopticCross(color: context.pal.primary)),
            ),
          ),
        ),
      );
}

/// Sun rays fanning down from the top centre, shimmering with [shimmer]
/// (0..1). Decorative.
class LightRaysPainter extends CustomPainter {
  final double shimmer;
  final double strength;
  LightRaysPainter({this.shimmer = 0.5, this.strength = 1});

  @override
  void paint(Canvas canvas, Size size) {
    final sigma = HeroAmbientSpec.raySigma(size);
    final (r, g, b) = HeroAmbientSpec.rayColor;
    for (final ray in HeroAmbientSpec.rays(size, shimmer: shimmer, strength: strength)) {
      final path = Path()
        ..moveTo(ray.origin.dx, ray.origin.dy)
        ..lineTo(ray.p1.dx, ray.p1.dy)
        ..lineTo(ray.p2.dx, ray.p2.dy)
        ..close();
      final paint = Paint()
        // Feathered sides: a ray is a soft beam, never a hard-edged wedge.
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma)
        ..shader = RadialGradient(
          center: Alignment.topCenter,
          radius: 1.0,
          colors: [Color.fromRGBO(r, g, b, ray.alpha), Color.fromRGBO(r, g, b, 0)],
        ).createShader(Rect.fromCircle(center: ray.origin, radius: ray.reach));
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(LightRaysPainter old) => old.shimmer != shimmer || old.strength != strength;
}

/// Tracks whether this widget is inside the viewport of the nearest
/// scrollable (used to pause ambient loops off-screen and to reveal/lazy
/// load sections).
mixin ViewportVisibility<T extends StatefulWidget> on State<T> {
  ScrollPosition? _position;
  bool visibleInViewport = false;
  double visibleViewportFraction = 0.0;
  double viewportCenterDistance = double.infinity;
  double? _lastCheckedPixels;
  double? _lastEffectiveTop;
  bool _checkedThisFrame = false;
  bool _scrollFrameCheckScheduled = false;
  bool _postFrameCheckScheduled = false;
  int _scrollFrameCallbackId = 0;

  /// Active enclosing [ScrollPosition], if any.
  ScrollPosition? get viewportScrollPosition => _position;

  /// Called when visibility changes.
  void onViewportVisibility(bool visible);

  /// Called when [visibleViewportFraction] changes.
  void onViewportFractionChanged(double fraction) {}

  /// Called after each viewport visibility check (layout or scroll tick).
  void onViewportChecked() {}

  /// Extra distance below the viewport that already counts as visible.
  double get viewportLead => 120;

  /// Whether this state still needs scroll-position visibility checks.
  /// One-shot consumers override this to return `false` once satisfied.
  bool get shouldTrackViewportVisibility => true;

  /// Detaches the active [ScrollPosition] listener immediately.
  void detachViewportVisibility() {
    _position?.removeListener(_onScrollPositionChanged);
    _position = null;
    _lastCheckedPixels = null;
    _lastEffectiveTop = null;
    _checkedThisFrame = false;
    if (_scrollFrameCheckScheduled) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(_scrollFrameCallbackId);
      _scrollFrameCheckScheduled = false;
    }
  }

  /// Coalesces post-frame layout/mount visibility checks to at most once per frame.
  void scheduleViewportCheck() {
    if (_postFrameCheckScheduled || !shouldTrackViewportVisibility) return;
    _postFrameCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameCheckScheduled = false;
      _check(force: true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!shouldTrackViewportVisibility) {
      detachViewportVisibility();
      return;
    }
    final p = Scrollable.maybeOf(context)?.position;
    if (p != _position) {
      _position?.removeListener(_onScrollPositionChanged);
      _position = p;
      _lastCheckedPixels = null;
      _lastEffectiveTop = null;
      _checkedThisFrame = false;
      _position?.addListener(_onScrollPositionChanged);
    }
    scheduleViewportCheck();
  }

  void _onScrollPositionChanged() {
    if (!shouldTrackViewportVisibility) {
      detachViewportVisibility();
      return;
    }
    if (!mounted) return;
    final pos = _position;
    final pixels = pos != null && pos.hasPixels ? pos.pixels : null;
    if (pixels != null && _lastCheckedPixels == pixels) return;

    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle) {
      if (_scrollFrameCheckScheduled) return;
      _scrollFrameCheckScheduled = true;
      _scrollFrameCallbackId = binding.scheduleFrameCallback((_) {
        _scrollFrameCheckScheduled = false;
        _check();
      });
      return;
    }

    if (_checkedThisFrame) {
      scheduleViewportCheck();
      return;
    }
    _check();
  }

  /// Refreshes visibility immediately if the attached [ScrollPosition] has
  /// moved since the last check; no-op when already up to date for this offset.
  void refreshViewportVisibilityIfStale() => _check();

  void _check({bool force = false}) {
    if (!mounted || !shouldTrackViewportVisibility) return;
    final pos = _position;
    final pixels = pos != null && pos.hasPixels ? pos.pixels : null;
    if (!force && pixels != null && _lastCheckedPixels == pixels) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final height = box.size.height;
    if (height <= 0) return;
    final prevPixels = _lastCheckedPixels;
    final prevTop = _lastEffectiveTop;
    _lastCheckedPixels = pixels;
    if (!_checkedThisFrame) {
      _checkedThisFrame = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkedThisFrame = false);
    }
    var top = box.localToGlobal(Offset.zero).dy;
    // During transientCallbacks (before SliverList flushes layout for the new
    // scroll offset), a sliver child's RenderBox still reports its previous
    // frame's top offset. Adjust by the scroll delta when top has not moved yet.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.transientCallbacks &&
        pixels != null &&
        prevPixels != null &&
        prevTop != null) {
      final scrollDelta = pixels - prevPixels;
      if (scrollDelta.abs() >= 2.0 && ((top - prevTop) + scrollDelta).abs() > scrollDelta.abs() * 0.5) {
        top -= scrollDelta;
      }
    }
    _lastEffectiveTop = top;
    final screen = MediaQuery.sizeOf(context).height;
    final v = top < screen + viewportLead && top + height > -viewportLead;
    final overlap = math.max(0.0, math.min(top + height, screen) - math.max(top, 0.0));
    final fraction = (overlap / height).clamp(0.0, 1.0);
    final prevVisible = visibleInViewport;
    final prevFraction = visibleViewportFraction;
    visibleInViewport = v;
    visibleViewportFraction = fraction;
    var focalDist = ((top + height * 0.5) - screen * 0.40).abs();
    if (fraction > 0 && top < screen * 0.20) focalDist -= 120.0;
    viewportCenterDistance = focalDist;
    if (v != prevVisible) onViewportVisibility(v);
    if (fraction != prevFraction) onViewportFractionChanged(fraction);
    onViewportChecked();
  }

  @override
  void dispose() {
    detachViewportVisibility();
    super.dispose();
  }
}

/// Pure decision helper: on web (where CanvasKit font rasterization during
/// scroll-triggered translate/fade can appear garbled or leave sections blank),
/// under reduced motion, or when ambient loops are disallowed, [Reveal] stays
/// static and immediately visible.
@visibleForTesting
bool revealShouldStayStatic({
  required bool isWeb,
  required bool reducedMotion,
  required bool ambientLoopAllowed,
}) =>
    isWeb || reducedMotion || !ambientLoopAllowed;

/// Fade-and-rise reveal the first time a section scrolls into view. Always
/// builds its child (finders, semantics and focus are unaffected); under
/// reduced motion / tests it shows the child as is. Persists its revealed
/// state in [PageStorage] (keyed by [storageKey], [key], or [child.key]) so
/// lazy scroll unmounts never replay the fade-in (ADR-203).
class Reveal extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Object? storageKey;
  const Reveal({super.key, required this.child, this.delay = Duration.zero, this.storageKey});

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin, ViewportVisibility<Reveal> {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))
    ..addStatusListener(_onAnimationStatus);
  CurvedAnimation? _curve;
  bool _static = true;
  bool _revealed = false;
  bool _settled = false;

  CurvedAnimation get _revealCurve => _curve ??= CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  Object? get _storageId => widget.storageKey ?? widget.key ?? widget.child.key;

  @override
  bool get shouldTrackViewportVisibility => !_static && !_revealed;

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_settled && mounted) {
      setState(() => _settled = true);
    }
  }

  void _restoreRevealedState() {
    if (_revealed) return;
    final id = _storageId;
    if (id == null) return;
    final stored = PageStorage.maybeOf(context)?.readState(context, identifier: ('reveal', id));
    if (stored == true) {
      _revealed = true;
      _settled = true;
      _c.value = 1;
    }
  }

  void _markRevealed() {
    _revealed = true;
    detachViewportVisibility();
    final id = _storageId;
    if (id != null) {
      PageStorage.maybeOf(context)?.writeState(context, true, identifier: ('reveal', id));
    }
  }

  void _startReveal() {
    if (!mounted || _revealed) return;
    _markRevealed();
    _c.forward();
  }

  @override
  void didChangeDependencies() {
    final width = MediaQuery.sizeOf(context).width;
    final platform = Theme.of(context).platform;
    _static = revealShouldStayStatic(
      isWeb: kIsWeb,
      reducedMotion: reducedMotionOf(context),
      ambientLoopAllowed: heroAmbientLoopAllowed(platform: platform, width: width),
    );
    if (_static) {
      _revealed = true;
      _settled = true;
      _c.value = 1;
    } else {
      _restoreRevealedState();
    }
    super.didChangeDependencies();
  }

  @override
  void didUpdateWidget(covariant Reveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_static && !_revealed) {
      scheduleViewportCheck();
    }
  }

  @override
  double get viewportLead => 20;

  @override
  void onViewportVisibility(bool visible) {
    if (!visible || _static || _revealed || _c.value > 0) return;
    if (widget.delay == Duration.zero) {
      _startReveal();
    } else {
      Future.delayed(widget.delay, _startReveal);
    }
  }

  @override
  void dispose() {
    _c.removeStatusListener(_onAnimationStatus);
    _curve?.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_static || _settled) return widget.child;
    if (_c.value == 0) {
      scheduleViewportCheck();
    }
    final curve = _revealCurve;
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        scheduleViewportCheck();
        return true;
      },
      child: SizeChangedLayoutNotifier(
        child: FadeTransition(
          opacity: curve,
          alwaysIncludeSemantics: true,
          child: AnimatedBuilder(
            animation: curve,
            child: widget.child,
            builder: (context, child) =>
                Transform.translate(offset: Offset(0, (20 * (1 - curve.value)).roundToDouble()), child: child),
          ),
        ),
      ),
    );
  }
}

/// Builds [builder] only once the slot comes near the viewport (lazy-loads
/// below-the-fold art); shows [placeholder] (same size) until then.
class LazyArt extends StatefulWidget {
  final WidgetBuilder builder;
  final Widget placeholder;
  const LazyArt({super.key, required this.builder, this.placeholder = const SizedBox.expand()});

  @override
  State<LazyArt> createState() => _LazyArtState();
}

class _LazyArtState extends State<LazyArt> with ViewportVisibility<LazyArt> {
  bool _load = false;

  @override
  double get viewportLead => 600;

  @override
  bool get shouldTrackViewportVisibility => !_load;

  @override
  void onViewportVisibility(bool visible) {
    if (visible && !_load) {
      _load = true;
      detachViewportVisibility();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => _load ? widget.builder(context) : widget.placeholder;
}

/// The animated golden-hour stage behind a hero or page header: the painting
/// (slow Ken Burns), a drifting gold-cloud haze, shimmering light rays and,
/// when [video] is allowed, a muted looping video that crossfades in over its
/// own first frame ([poster]). Everything holds still under reduced motion,
/// when [motion] is off (admin switch), off-screen, and in tests.
///
/// Seamless by construction (PR #15): every layer covers the whole stage;
/// the haze is a mirrored strip (no tile seam) feathered top-to-bottom; the
/// rays are blurred; and the stage dissolves to transparent at the bottom
/// ([BottomFeather]) so the page backdrop shows through — no box edges.
class HeroStage extends StatefulWidget {
  final String image;
  final Alignment alignment;
  final bool motion;
  final String? video;

  /// First frame of [video] (shown, precached, until the video plays and
  /// whenever it cannot). Without it the painting [image] is the poster.
  final String? poster;
  final double rays;

  /// Dissolve into the page at the bottom edge.
  final bool fadeBottom;

  /// The season theme's colour wash over the art ([OccasionColors.heroTint],
  /// admin switch `heroSeasonTint`, ADR-050). A separate top layer: the Ken
  /// Burns, the haze and the rays are not touched.
  final bool tint;

  const HeroStage({
    super.key,
    required this.image,
    this.alignment = Alignment.center,
    this.motion = true,
    this.video,
    this.poster,
    this.rays = 1,
    this.fadeBottom = true,
    this.tint = true,
  });

  /// Extra quiet window after [ContentReady.whenIdle] on web before loading
  /// deferred desktop hero layers (`hero_clip`, `hero_dom`).
  static const Duration postQuietDelay = Duration(milliseconds: 1200);

  /// Minimum visible fraction of the hero required before loading or mounting
  /// deferred desktop hero layers.
  static const double minLayerLoadVisibleFraction = 0.4;

  @visibleForTesting
  static Duration? debugPostQuietDelayOverride;

  @visibleForTesting
  static bool? debugHeroAmbientInDomOverride;

  @visibleForTesting
  static VoidCallback? debugOnHeroClipLoad;

  @visibleForTesting
  static VoidCallback? debugOnHeroDomLoad;

  @visibleForTesting
  static VoidCallback? debugOnHeroToggleGeometryCheck;

  @override
  State<HeroStage> createState() => _HeroStageState();
}

class _HeroStageState extends State<HeroStage>
    with TickerProviderStateMixin, ViewportVisibility<HeroStage>, WidgetsBindingObserver {
  // One slow master clock (60 s); every layer derives its phase from it.
  late final AnimationController _clock = AnimationController(vsync: this, duration: HeroAmbientSpec.clock);
  late final AnimationController _stillFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final Animation<double> _stillFadeAnim = CurvedAnimation(
    parent: _stillFade,
    curve: Curves.easeOut,
  );
  bool _canAnimate = false;
  bool _ambient = false;
  bool _videoOn = false;
  bool _phoneLike = false;
  bool _foreground = true;
  bool _clipReady = false;
  bool _domReady = false;
  bool _clipLoaded = false;
  bool _domLoaded = false;
  bool _clipLoading = false;
  bool _domLoading = false;
  bool _layersScheduled = false;
  bool _quietElapsed = false;
  Timer? _quietTimer;
  ValueNotifier<bool>? _scrollIdleNotifier;
  final _idleWaiter = ContentReadyWaiter();
  final GlobalKey _toggleKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    userMotionPaused.addListener(_onUserPauseChanged);
  }

  void _onUserPauseChanged() {
    if (!mounted) return;
    _ambient = _canAnimate && !userMotionPaused.value;
    _sync();
    _scheduleDesktopLayers();
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    _sync();
    if ((_videoOn || _domAmbient) && mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scrollIdleNotifier != viewportScrollPosition?.isScrollingNotifier) {
      _detachScrollIdleListener();
    }
    // Narrow layout only. Native Android/iOS already stop the clock via
    // heroAmbientLoopAllowed; a wide test surface (and a tablet) keeps the
    // still rays. The video gate is separate and stays off on every phone OS.
    _phoneLike = MediaQuery.sizeOf(context).width < 600;
    _canAnimate = widget.motion && !mobileMotionSuppressed(context);
    _ambient = _canAnimate && !userMotionPaused.value;
    _videoOn = widget.video != null && heroVideoAllowed(context, adminOn: widget.motion);
    // Decode the still at display cacheWidth before it is needed (no pop-in,
    // no duplicate full-resolution decode — ADR-202).
    precacheImage(heroStillImageProvider(context, _still), context).ignore();
    _sync();
    _scheduleDesktopLayers();
  }

  bool get _postQuietReady => !ContentReady.isWeb || _quietElapsed;

  bool get _isViewportScrolling => viewportScrollPosition?.isScrollingNotifier.value ?? false;

  bool get _canMountDesktopLayers =>
      _postQuietReady && visibleViewportFraction >= HeroStage.minLayerLoadVisibleFraction && !_isViewportScrolling;

  void _detachScrollIdleListener() {
    _scrollIdleNotifier?.removeListener(_onScrollIdleChanged);
    _scrollIdleNotifier = null;
  }

  void _armScrollIdleListener() {
    final notifier = viewportScrollPosition?.isScrollingNotifier;
    if (notifier == null || !notifier.value || _scrollIdleNotifier == notifier) return;
    _detachScrollIdleListener();
    _scrollIdleNotifier = notifier;
    notifier.addListener(_onScrollIdleChanged);
  }

  void _onScrollIdleChanged() {
    if (_scrollIdleNotifier?.value ?? false) return;
    _detachScrollIdleListener();
    if (!mounted) return;
    _check(force: true);
    _loadDesktopLayers();
  }

  void _completeDeferredLoad(bool allowed, VoidCallback markReady) {
    if (!mounted) return;
    if (_canMountDesktopLayers && allowed) {
      setState(markReady);
    } else if (_isViewportScrolling) {
      _armScrollIdleListener();
    }
  }

  /// Desktop web loads the video and CSS ambient chunks after `app-content-ready`,
  /// browser idle, and the post-quiet window, and only while scroll is idle and
  /// the hero meaningfully occupies the viewport. Phones never call this.
  void _scheduleDesktopLayers() {
    final needClip = _videoOn && !_clipReady && (!_clipLoading || _clipLoaded) && !userMotionPaused.value;
    final needDom = _domAmbient && !_domReady && (!_domLoading || _domLoaded);
    if (!needClip && !needDom) return;
    if (_postQuietReady) {
      _loadDesktopLayers();
      return;
    }
    if (_layersScheduled) return;
    _layersScheduled = true;
    ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) {
      if (!mounted) return;
      final delay = HeroStage.debugPostQuietDelayOverride ?? HeroStage.postQuietDelay;
      _quietTimer?.cancel();
      _quietTimer = Timer(delay, () {
        _quietTimer = null;
        _layersScheduled = false;
        if (!mounted) return;
        _quietElapsed = true;
        _loadDesktopLayers();
      });
    });
  }

  void _loadDesktopLayers() {
    if (!_canMountDesktopLayers) {
      if (_postQuietReady && _isViewportScrolling) _armScrollIdleListener();
      return;
    }
    var shouldMount = false;
    if (_videoOn && !_clipReady && !userMotionPaused.value) {
      if (_clipLoaded) {
        _clipReady = true;
        shouldMount = true;
      } else if (!_clipLoading) {
        _clipLoading = true;
        HeroStage.debugOnHeroClipLoad?.call();
        hero_clip.loadLibrary().then((_) {
          _clipLoading = false;
          _clipLoaded = true;
          _completeDeferredLoad(_videoOn && !userMotionPaused.value && !_clipReady, () => _clipReady = true);
        }, onError: (Object e, StackTrace st) {
          _clipLoading = false;
          ErrorReporting.capture(e, st, section: 'deferred_chunk', source: 'hero_video');
        });
      }
    }
    if (_domAmbient && !_domReady) {
      if (_domLoaded) {
        _domReady = true;
        shouldMount = true;
      } else if (!_domLoading) {
        _domLoading = true;
        HeroStage.debugOnHeroDomLoad?.call();
        hero_dom.loadLibrary().then((_) {
          _domLoading = false;
          _domLoaded = true;
          _completeDeferredLoad(_domAmbient && !_domReady, () => _domReady = true);
        }, onError: (Object e, StackTrace st) {
          _domLoading = false;
          ErrorReporting.capture(e, st, section: 'deferred_chunk', source: 'hero_ambient');
        });
      }
    }
    if (shouldMount && mounted) setState(() {});
  }

  String get _still => heroStillAsset(
        image: widget.image,
        poster: widget.poster,
        videoPlaying: _videoOn,
        phoneLike: _phoneLike,
      );

  @override
  void didUpdateWidget(covariant HeroStage old) {
    super.didUpdateWidget(old);
    if (old.motion != widget.motion || old.video != widget.video || old.image != widget.image) {
      didChangeDependencies();
    }
  }

  @override
  void onViewportVisibility(bool visible) {
    _sync();
    if (visible) _scheduleDesktopLayers();
    if ((_videoOn || _domAmbient) && mounted) setState(() {}); // pause / resume the video / DOM layer
  }

  @override
  void onViewportFractionChanged(double fraction) {
    if (fraction >= HeroStage.minLayerLoadVisibleFraction) {
      _scheduleDesktopLayers();
    }
  }

  @override
  void onViewportChecked() => _syncHeroToggleVisible();

  void _syncHeroToggleVisible() {
    if (!visibleInViewport || !mounted || !_canAnimate) {
      setHeroMotionToggleVisible(this, visible: false);
      return;
    }
    HeroStage.debugOnHeroToggleGeometryCheck?.call();
    var visible = false;
    final toggleBox = _toggleKey.currentContext?.findRenderObject();
    if (toggleBox is RenderBox && toggleBox.hasSize && toggleBox.attached) {
      final top = toggleBox.localToGlobal(Offset.zero).dy;
      final bottom = top + toggleBox.size.height;
      final scrollBox = Scrollable.maybeOf(context)?.context.findRenderObject();
      final hasScroll = scrollBox is RenderBox && scrollBox.hasSize && scrollBox.attached;
      final viewTop = hasScroll ? scrollBox.localToGlobal(Offset.zero).dy : 0.0;
      final viewBottom = hasScroll ? viewTop + scrollBox.size.height : MediaQuery.sizeOf(context).height;
      visible = top >= viewTop - 4 && bottom <= viewBottom + 4;
    }
    setHeroMotionToggleVisible(this, visible: visible);
  }

  bool get _ambientInDom => HeroStage.debugHeroAmbientInDomOverride ?? heroAmbientInDom;

  /// Web: the haze and the soft top-down warmth are a CSS-animated DOM layer
  /// ([HeroAmbientLayer], ADR-037) instead of a Flutter repaint every frame.
  bool get _domAmbient => _ambient && _ambientInDom;

  bool get _bootReady => !ContentReady.isWeb || ContentReady.idle;

  /// The Flutter clock runs only for what Flutter still animates: everything
  /// off the web, and the Ken Burns of the painting (no video) on the web.
  /// It stops when the app is not in the foreground and waits for
  /// [ContentReady.whenIdle] on web so nothing ticks invisibly behind `#splash`.
  bool get _needsClock => _foreground && _ambient && (!_ambientInDom || !_videoOn);

  void _sync() {
    final run = _needsClock && visibleInViewport && _bootReady;
    if (run && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!run && _clock.isAnimating) {
      _clock.stop();
    }
    if (!_bootReady && _needsClock) {
      _idleWaiter.waitOnce(
        () => ContentReady.whenIdlePriority(IdlePriority.ambient),
        isMounted: () => mounted,
        onReady: () {
          _sync();
          setState(() {});
        },
      );
    }
  }

  @override
  void dispose() {
    setHeroMotionToggleVisible(this, visible: false);
    _quietTimer?.cancel();
    _quietTimer = null;
    _detachScrollIdleListener();
    userMotionPaused.removeListener(_onUserPauseChanged);
    WidgetsBinding.instance.removeObserver(this);
    (_stillFadeAnim as CurvedAnimation).dispose();
    _stillFade.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stillName = _still;
    final still = Image.asset(
      stillName,
      key: const Key('heroStill'),
      fit: BoxFit.cover,
      alignment: widget.alignment,
      gaplessPlayback: true,
      opacity: _stillFadeAnim,
      cacheWidth: heroCacheWidth(context, stillName),
      // First paint: fade in via Image's opacity animation (zero saveLayer).
      frameBuilder: (context, child, frame, sync) {
        if (sync) {
          if (_stillFade.value != 1) _stillFade.value = 1;
        } else if (frame != null &&
            _stillFade.status != AnimationStatus.forward &&
            _stillFade.status != AnimationStatus.completed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                _stillFade.status != AnimationStatus.forward &&
                _stillFade.status != AnimationStatus.completed) {
              _stillFade.forward();
            }
          });
        }
        return child;
      },
    );
    final artStill = sceneArt(context, still);
    // Ken Burns only on the painting: the video carries its own motion and
    // must stay registered with its poster. Also stay still on web until
    // ContentReady.whenIdlePriority(IdlePriority.ambient) completes.
    final kenBurns = _ambient && !_videoOn && _bootReady;
    final art = context.pal;
    final tintColors = widget.tint ? art.heroTint : null;
    final paused = userMotionPaused.value;
    final playing = visibleInViewport && _foreground && !paused;
    final stage = ExcludeSemantics(
      child: ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(
            key: const Key('heroBaseFill'),
            color: art.dark ? art.background : art.poster.espressoSurface,
          ),
          kenBurns
              ? AnimatedBuilder(
                  animation: _clock,
                  child: artStill,
                  builder: (context, child) => Transform.scale(
                    alignment: Alignment.bottomCenter,
                    scale: 1 + 0.06 * (0.5 - 0.5 * math.cos(_clock.value * 2 * math.pi)),
                    child: child,
                  ),
                )
              : artStill,
          // The bundled clip only: the YouTube hero video library was removed
          // (owner request, 4 Nov 2026 — ADR-036).
          if (_videoOn && _clipReady && _postQuietReady && widget.video != null)
            hero_clip.HeroVideo(
              key: ValueKey(widget.video),
              asset: widget.video!,
              alignment: widget.alignment,
              play: playing,
              cssFilter: art.artCssFilter,
            ),
          if (_domAmbient && _domReady && _postQuietReady)
            hero_dom.HeroAmbientLayer(
              key: ValueKey('ambient-${widget.rays > 0}'),
              haze: true,
              rays: widget.rays,
              play: playing,
              cssFilter: art.artCssFilter,
              clouds: ArtAssets.clouds,
            ),
          if (_ambient && !_domAmbient) sceneArt(context, _HazeDrift(clock: _clock)),
          // Phones skip the 14 blurred rays (a still MaskFilter is a large raster).
          if (widget.rays > 0 && !_domAmbient && !_phoneLike)
            RepaintBoundary(
              child: sceneArt(
                context,
                AnimatedBuilder(
                  animation: _clock,
                  builder: (context, _) => CustomPaint(
                    painter: LightRaysPainter(
                        shimmer: _ambient
                            ? _clock.value * (HeroAmbientSpec.clock.inMilliseconds / HeroAmbientSpec.shimmerCycle.inMilliseconds) % 1
                            : HeroAmbientSpec.stillShimmer,
                        strength: widget.rays),
                  ),
                ),
              ),
            ),
          // Season wash (ADR-050): a still gradient above every layer with
          // BottomFeather folded straight into the gradient stops (zero ShaderMask).
          if (tintColors != null)
            IgnorePointer(
              child: () {
                final folded = widget.fadeBottom
                    ? foldBottomFeatherIntoGradient(tintColors, art.heroTintStops)
                    : (colors: tintColors, stops: art.heroTintStops);
                return DecoratedBox(
                  key: const Key('heroSeasonTint'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: folded.colors,
                      stops: folded.stops,
                    ),
                  ),
                );
              }(),
            ),
          // Folded golden-hour warmth + subtle espresso depth + smoothstep ivory
          // mist dissolve at the bottom edge (single pass, zero ShaderMask).
          if (widget.fadeBottom)
            IgnorePointer(
              child: DecoratedBox(
                key: const Key('heroBottomFade'),
                decoration: BoxDecoration(
                  gradient: goldenHourHeroOverlayGradient(
                    canvasColor: art.canvas,
                    warmthColor: art.poster.glow,
                    espressoColor: art.poster.espressoSurface,
                    dark: art.dark,
                    fadeBottom: true,
                  ),
                ),
              ),
            ),
          // Tiny static cached bezier mist arc dissolving the lower horizon
          // into the page canvas (`shouldRepaint => false`, zero bitmaps).
          if (widget.fadeBottom)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 44,
              child: RepaintBoundary(
                key: ValueKey<int>(art.canvas.toARGB32()),
                child: IgnorePointer(
                  child: CustomPaint(
                    key: const Key('heroMistArc'),
                    painter: _HeroMistArcPainter(art.canvas),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
    if (!_canAnimate) return stage;
    return Stack(
      fit: StackFit.expand,
      children: [
        stage,
        Positioned.fill(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Align(
                alignment: AlignmentDirectional.bottomEnd,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 20, bottom: 14),
                  child: HeroMotionToggle(
                    key: _toggleKey,
                    paused: paused,
                    onToggle: toggleUserMotionPaused,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Static cached soft cloud/mist bezier arc at the hero's bottom horizon.
class _HeroMistArcPainter extends CustomPainter {
  final Color color;
  const _HeroMistArcPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.62)
      ..quadraticBezierTo(size.width * 0.28, size.height * 0.14, size.width * 0.52, size.height * 0.42)
      ..quadraticBezierTo(size.width * 0.76, size.height * 0.68, size.width, size.height * 0.28)
      ..lineTo(size.width, size.height)
      ..close();
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.0), color.withValues(alpha: 0.65), color],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HeroMistArcPainter old) => false;
}

/// Gold haze drifting sideways across the whole stage without any `ShaderMask`
/// `saveLayer`. The strip is the cloud texture, its mirror image, then the
/// texture again, so neighbours meet edge-to-edge without a seam and the loop
/// restarts on an identical frame.
class _HazeDrift extends StatelessWidget {
  final Animation<double> clock;
  const _HazeDrift({required this.clock});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        key: const Key('heroHaze'),
        builder: (context, c) {
          final w = c.maxWidth, h = c.maxHeight;
          final dpr = math.min(MediaQuery.devicePixelRatioOf(context), kHeroMaxDpr);
          final px = w.isFinite ? (w * dpr).round().clamp(1, ArtAssets.pixelWidth(ArtAssets.clouds)!) : 960;
          Widget tile(bool mirror) {
            final img = Image.asset(
              ArtAssets.clouds,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              opacity: const AlwaysStoppedAnimation<double>(0.24),
              cacheWidth: px,
            );
            return SizedBox(width: w, height: h, child: mirror ? Transform.flip(flipX: true, child: img) : img);
          }

          return AnimatedBuilder(
            animation: clock,
            child: OverflowBox(
              // Physical left (not start): in RTL a start-aligned strip would
              // hang off the right edge and leave an empty band (a hard edge).
              alignment: Alignment.topLeft,
              minWidth: w * 3,
              maxWidth: w * 3,
              child: Row(textDirection: TextDirection.ltr, children: [tile(false), tile(true), tile(false)]),
            ),
            builder: (context, child) => Transform.translate(
              offset: Offset(-2 * w * clock.value, 0),
              child: child,
            ),
          );
        },
      );
}

/// Soft cream glow behind hero / header text so it keeps AA contrast over any
/// part of the painting. An elliptical radial glow that bleeds past the text
/// box and fades to nothing well inside the bleed — never a visible box.
class TextScrim extends StatelessWidget {
  final Widget child;
  final double opacity;

  /// How far the glow spreads beyond the text box on each side.
  final EdgeInsets bleed;
  const TextScrim({
    super.key,
    required this.child,
    this.opacity = 0.86,
    this.bleed = const EdgeInsets.symmetric(horizontal: 56, vertical: 40),
  });

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -bleed.left,
            right: -bleed.right,
            top: -bleed.top,
            bottom: -bleed.bottom,
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: CustomPaint(key: const Key('textScrimGlow'), painter: _GlowPainter(context.pal.background, opacity)),
              ),
            ),
          ),
          child,
        ],
      );
}

/// An ellipse-shaped radial glow filling its box and reaching zero alpha
/// exactly at the box's inscribed ellipse (so nothing is left at the edges).
class _GlowPainter extends CustomPainter {
  final Color color;
  final double opacity;
  _GlowPainter(this.color, this.opacity);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rx = size.width / 2, ry = size.height / 2;
    canvas.save();
    canvas.translate(rx, ry);
    canvas.scale(1, ry / rx);
    final r = Rect.fromCircle(center: Offset.zero, radius: rx);
    // Eased falloff: a plateau behind the words, then a long soft tail.
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          for (final a in const [1.0, 0.9, 0.62, 0.3, 0.1, 0.0]) color.withValues(alpha: opacity * a),
        ],
        stops: const [0, 0.38, 0.6, 0.78, 0.9, 1],
      ).createShader(r);
    canvas.drawCircle(Offset.zero, rx, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.color != color || old.opacity != opacity;
}
