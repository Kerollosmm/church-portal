import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/content_ready.dart';
import 'hero_ambient_spec.dart';
import 'hero_feather.dart';

/// The hero's gold haze drift and soft top-down light warmth as one platform
/// view (ADR-037), stacked right above the hero `<video>`:
///
/// - **Haze**: the cloud texture, its mirror image and the texture again drawn
///   onto a single 3-tile `<canvas>` strip (so CSS `background-image` never
///   registers as a late HTML LCP candidate), veiled top-to-bottom
///   ([HeroAmbientSpec.hazeVeil]) with a CSS mask and slid two stage widths per
///   minute with a CSS transform animation, like Flutter `_HazeDrift`.
/// - **Light warmth**: a single pure-CSS radial glow using
///   [HeroAmbientSpec.rayColor] with a gentle compositor-only opacity breath on
///   [HeroAmbientSpec.shimmerCycle], avoiding multi-canvas blur rasterization
///   and additive ray canvases.
///
/// The layers are built once the page is complete and idle
/// ([ContentReady.whenIdle], ADR-038) and fade in, so they never compete with
/// the first content; the poster below stays the LCP element.
class HeroAmbientLayer extends StatefulWidget {
  final bool haze;
  final double rays;
  final bool play;
  final String cssFilter;
  final String clouds;
  const HeroAmbientLayer({
    super.key,
    required this.haze,
    required this.rays,
    required this.play,
    required this.clouds,
    this.cssFilter = 'none',
  });

  @override
  State<HeroAmbientLayer> createState() => _HeroAmbientLayerState();
}

class _HeroAmbientLayerState extends State<HeroAmbientLayer> {
  web.HTMLDivElement? _host;
  web.HTMLCanvasElement? _hazeCanvas;
  web.HTMLImageElement? _hazeImage;
  web.HTMLDivElement? _warmthWrap;
  Size _hazeDrawn = Size.zero;
  web.ResizeObserver? _observer;

  static String _css() {
    final veil = [
      for (final (a, s) in HeroAmbientSpec.hazeVeil)
        'rgba(0,0,0,${a.toStringAsFixed(3)}) ${(s * 100).toStringAsFixed(1)}%',
    ].join(', ');
    final (r, g, b) = HeroAmbientSpec.rayColor;
    return '@keyframes hk-haze{from{transform:translate3d(0,0,0)}to{transform:translate3d(-66.6667%,0,0)}}'
        '@keyframes hk-warmth{0%,100%{opacity:0.75}50%{opacity:1}}'
        '.hk-host{position:relative;width:100%;height:100%;overflow:hidden;pointer-events:none;direction:ltr;isolation:isolate}'
        '.hk-haze{position:absolute;top:0;left:0;width:300%;height:100%;display:block;opacity:0;transition:opacity .8s ease-out;'
        'will-change:transform;animation:hk-haze ${HeroAmbientSpec.hazeCycle.inMilliseconds}ms linear infinite;'
        '-webkit-mask-image:linear-gradient(to bottom, $veil);mask-image:linear-gradient(to bottom, $veil)}'
        '.hk-in .hk-haze.hk-ready{opacity:1}'
        '.hk-warmth-wrap{position:absolute;inset:0;opacity:0;transition:opacity .6s ease-out}'
        '.hk-in .hk-warmth-wrap{opacity:var(--hk-warmth-alpha,1)}'
        '.hk-warmth{position:absolute;inset:0;'
        'background:radial-gradient(ellipse 75% 68% at 50% -6%,rgba($r,$g,$b,0.34) 0%,rgba($r,$g,$b,0.16) 42%,rgba($r,$g,$b,0) 78%);'
        'animation:hk-warmth ${HeroAmbientSpec.shimmerCycle.inMilliseconds}ms ease-in-out infinite}'
        '.hk-paused .hk-haze,.hk-paused .hk-warmth{animation-play-state:paused}'
        '@media (prefers-reduced-motion: reduce){'
        '.hk-haze,.hk-warmth{animation:none!important;transition:none!important}'
        '.hk-warmth-wrap{transition:none!important}}';
  }

  void _created(Object o) {
    final host = o as web.HTMLDivElement;
    _host = host;
    final mask = BottomFeather.cssMask;
    host
      ..className = 'hk-host'
      ..setAttribute('aria-hidden', 'true')
      ..style.cssText = 'filter:${widget.cssFilter};-webkit-mask-image:$mask;mask-image:$mask;';
    final style = web.document.createElement('style') as web.HTMLStyleElement..textContent = _css();
    host.append(style);
    _syncPlay();
    ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) {
      if (!identical(_host, host)) return; // disposed meanwhile
      _buildLayers(host);
    });
  }

  void _buildLayers(web.HTMLDivElement host) {
    if (widget.haze) {
      _buildHaze(host);
    }
    if (widget.rays > 0) {
      _buildWarmth(host);
    }
    if (widget.haze) {
      _observer = web.ResizeObserver(((JSArray<web.ResizeObserverEntry> _, web.ResizeObserver _) {
        _scheduleDraw();
      }).toJS)
        ..observe(host);
    }
    _syncPlay();
    // Next frame: let the ambient layers start transparent, then fade in.
    web.window.requestAnimationFrame(((double _) {
      if (identical(_host, host)) host.classList.add('hk-in');
    }).toJS);
  }

  void _buildHaze(web.HTMLDivElement host) {
    final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement..className = 'hk-haze';
    _hazeCanvas = canvas;
    host.append(canvas);
    _loadHazeImage(host, widget.clouds);
  }

  void _buildWarmth(web.HTMLDivElement host) {
    final wrap = web.document.createElement('div') as web.HTMLDivElement..className = 'hk-warmth-wrap';
    wrap.style.setProperty('--hk-warmth-alpha', widget.rays.clamp(0.0, 1.0).toStringAsFixed(3));
    final glow = web.document.createElement('div') as web.HTMLDivElement..className = 'hk-warmth';
    wrap.append(glow);
    _warmthWrap = wrap;
    host.append(wrap);
  }

  void _loadHazeImage(web.HTMLDivElement host, String cloudsAsset) {
    _hazeDrawn = Size.zero;
    final img = web.HTMLImageElement()
      ..decoding = 'async'
      ..alt = '';
    _hazeImage = img;
    void onReady() {
      if (!identical(_host, host) || !identical(_hazeImage, img)) return;
      final size = Size(host.clientWidth.toDouble(), host.clientHeight.toDouble());
      if (!size.isEmpty) _drawHazeIfNeeded(size);
    }

    img.addEventListener('load', ((web.Event _) => onReady()).toJS);
    img.src = ui_web.assetManager.getAssetUrl(cloudsAsset);
    if (img.complete && img.naturalWidth > 0) onReady();
  }

  void _scheduleDraw() {
    final host = _host;
    if (host == null || _hazeCanvas == null) return;
    final size = Size(host.clientWidth.toDouble(), host.clientHeight.toDouble());
    if (size.isEmpty) return;
    _drawHazeIfNeeded(size);
  }

  void _drawHazeIfNeeded(Size size) {
    final canvas = _hazeCanvas;
    final img = _hazeImage;
    if (canvas == null || img == null || !img.complete || img.naturalWidth <= 0) return;
    if (size == _hazeDrawn) return;
    _hazeDrawn = size;
    _drawHazeStrip(canvas, img, size);
    if (!canvas.classList.contains('hk-ready')) {
      web.window.requestAnimationFrame(((double _) {
        if (identical(_hazeCanvas, canvas)) canvas.classList.add('hk-ready');
      }).toJS);
    }
  }

  void _drawHazeStrip(web.HTMLCanvasElement canvas, web.HTMLImageElement img, Size size) {
    final nw = img.naturalWidth;
    final nh = img.naturalHeight;
    if (nw <= 0 || nh <= 0) return;
    // Cap per-tile backing width to the texture's natural width so wide desktop
    // viewports avoid oversized GPU backing stores while CSS scales smoothly.
    final scale = math.min(1.0, nw / size.width);
    final cw = math.max(3, (size.width * scale * 3).round());
    final ch = math.max(1, (size.height * scale).round());
    canvas
      ..width = cw
      ..height = ch;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx == null) return;
    ctx.clearRect(0, 0, cw, ch);
    final tileW = cw / 3;
    final cover = math.max(tileW / nw, ch / nh);
    final drawW = nw * cover;
    final drawH = nh * cover;
    final dx = (tileW - drawW) / 2;
    final dy = (ch - drawH) / 2;
    for (var i = 0; i < 3; i++) {
      final x0 = i * tileW;
      ctx
        ..save()
        ..beginPath()
        ..rect(x0, 0, tileW, ch)
        ..clip();
      if (i == 1) {
        ctx
          ..translate(x0 + tileW, 0)
          ..scale(-1, 1);
      } else {
        ctx.translate(x0, 0);
      }
      ctx.drawImage(img, dx, dy, drawW, drawH);
      ctx.restore();
    }
  }

  void _syncPlay() {
    final host = _host;
    if (host == null) return;
    if (widget.play) {
      host.classList.remove('hk-paused');
    } else {
      host.classList.add('hk-paused');
    }
  }

  @override
  void didUpdateWidget(covariant HeroAmbientLayer old) {
    super.didUpdateWidget(old);
    if (old.play != widget.play) _syncPlay();
    if (old.cssFilter != widget.cssFilter) _host?.style.filter = widget.cssFilter;
    if (old.clouds != widget.clouds && _host != null && _hazeCanvas != null) {
      _loadHazeImage(_host!, widget.clouds);
    }
    if (old.rays != widget.rays) {
      final wrap = _warmthWrap;
      if (wrap != null) {
        wrap.style.setProperty('--hk-warmth-alpha', widget.rays.clamp(0.0, 1.0).toStringAsFixed(3));
      } else if (widget.rays > 0 && _host != null && _host!.classList.contains('hk-in')) {
        _buildWarmth(_host!);
      }
    }
  }

  @override
  void dispose() {
    _observer?.disconnect();
    _observer = null;
    _host = null;
    _hazeCanvas = null;
    _hazeImage = null;
    _warmthWrap = null;
    _hazeDrawn = Size.zero;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: HtmlElementView.fromTagName(tagName: 'div', isVisible: true, onElementCreated: _created),
      );
}
