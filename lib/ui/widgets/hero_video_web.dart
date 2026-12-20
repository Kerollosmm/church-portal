import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/content_ready.dart';
import 'hero_feather.dart';

/// Muted looping background video (web): painted onto a `<canvas>` from an
/// off-DOM `<video>` element (`display:block`, CSS cover crop + feather mask +
/// filter, faded in on `playing`). Keeping the `<video>` off-DOM avoids Chrome
/// treating its late post-splash frame as a Largest Contentful Paint element,
/// while starting the mp4 only after [ContentReady.whenIdle] (ADR-038).
/// The hero stage does not build this widget on phones, so mobile web never
/// requests the mp4 at all.
class HeroVideo extends StatefulWidget {
  final String asset;
  final Alignment alignment;
  final bool play;

  /// CSS filter of the frame on the web ('none', or a dark theme's sombre
  /// filter); on Android / iOS the caller's [ColorFiltered] applies.
  final String cssFilter;
  const HeroVideo(
      {super.key, required this.asset, required this.alignment, required this.play, this.cssFilter = 'none'});

  @override
  State<HeroVideo> createState() => _HeroVideoState();
}

class _HeroVideoState extends State<HeroVideo> {
  static const double _minFrameIntervalMs = 32;

  web.HTMLCanvasElement? _canvas;
  web.CanvasRenderingContext2D? _ctx;
  web.HTMLVideoElement? _video;
  web.ResizeObserver? _observer;
  bool _hasSource = false;
  bool _playing = false;
  int? _rafId;
  double _lastDrawTs = -_minFrameIntervalMs;

  void _created(Object o) {
    final canvas = o as web.HTMLCanvasElement;
    _canvas = canvas;
    _ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    final mask = BottomFeather.cssMask;
    canvas
      ..className = 'hk-video'
      ..setAttribute('aria-hidden', 'true')
      ..setAttribute('tabindex', '-1')
      ..style.cssText = 'width:100%;height:100%;display:block;pointer-events:none;background:transparent;'
          'opacity:0;transition:opacity 1.2s ease-out;filter:${widget.cssFilter};'
          '-webkit-mask-image:$mask;mask-image:$mask;';

    final v = _createOffDomVideo();
    _video = v;
    _observer = web.ResizeObserver(((JSArray<web.ResizeObserverEntry> _, web.ResizeObserver _) {
      _resizeCanvas();
      if (_playing) _drawFrame();
    }).toJS)
      ..observe(canvas);

    ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) {
      if (!identical(_video, v)) return; // disposed meanwhile
      v.src = ui_web.assetManager.getAssetUrl(widget.asset);
      _hasSource = true;
      _sync();
    });
  }

  web.HTMLVideoElement _createOffDomVideo() {
    final v = (web.document.createElement('video') as web.HTMLVideoElement)
      ..muted = true
      ..defaultMuted = true
      ..loop = true
      ..autoplay = false
      ..preload = 'auto'
      ..playsInline = true
      ..disablePictureInPicture = true
      ..setAttribute('muted', '')
      ..setAttribute('playsinline', '')
      ..setAttribute('webkit-playsinline', '');
    v.addEventListener('playing', ((web.Event _) => _onPlaying(v)).toJS);
    v.addEventListener('pause', ((web.Event _) => _stopLoop()).toJS);
    return v;
  }

  void _onPlaying(web.HTMLVideoElement v) {
    if (!identical(_video, v)) return;
    _playing = true;
    _lastDrawTs = -_minFrameIntervalMs;
    _resizeCanvas();
    _drawFrame();
    _canvas?.style.opacity = '1';
    _scheduleNextFrame();
  }

  void _resizeCanvas() {
    final canvas = _canvas;
    if (canvas == null) return;
    final w = canvas.clientWidth;
    final h = canvas.clientHeight;
    if (w <= 0 || h <= 0) return;
    final dpr = web.window.devicePixelRatio.clamp(1.0, 2.0);
    final vw = _video?.videoWidth ?? 0;
    final maxW = vw > 0 ? vw.toDouble() : 1920.0;
    final scale = math.min(dpr, maxW / w);
    final cw = math.max(1, (w * scale).round());
    final ch = math.max(1, (h * scale).round());
    if (canvas.width != cw || canvas.height != ch) {
      canvas
        ..width = cw
        ..height = ch;
    }
  }

  void _drawFrame() {
    final canvas = _canvas;
    final ctx = _ctx;
    final v = _video;
    if (canvas == null || ctx == null || v == null || v.readyState < 2) return;
    final vw = v.videoWidth.toDouble();
    final vh = v.videoHeight.toDouble();
    final cw = canvas.width.toDouble();
    final ch = canvas.height.toDouble();
    if (vw <= 0 || vh <= 0 || cw <= 0 || ch <= 0) return;

    final srcAspect = vw / vh;
    final dstAspect = cw / ch;
    var sx = 0.0;
    var sy = 0.0;
    var sw = vw;
    var sh = vh;
    if (srcAspect > dstAspect) {
      sw = vh * dstAspect;
      sx = (vw - sw) * ((widget.alignment.x + 1) * 0.5);
    } else if (srcAspect < dstAspect) {
      sh = vw / dstAspect;
      sy = (vh - sh) * ((widget.alignment.y + 1) * 0.5);
    }
    ctx.drawImage(v, sx, sy, sw, sh, 0, 0, cw, ch);
  }

  void _scheduleNextFrame() {
    if (_rafId != null || !_playing || !widget.play || _canvas == null) return;
    _rafId = web.window.requestAnimationFrame(((double ts) {
      _rafId = null;
      if (!_playing || !widget.play || _canvas == null) return;
      if (ts - _lastDrawTs >= _minFrameIntervalMs) {
        _lastDrawTs = ts;
        _drawFrame();
      }
      _scheduleNextFrame();
    }).toJS);
  }

  void _stopLoop() {
    _playing = false;
    final id = _rafId;
    if (id != null) {
      _rafId = null;
      web.window.cancelAnimationFrame(id);
    }
  }

  void _sync() {
    final v = _video;
    if (v == null || !_hasSource) return;
    if (widget.play) {
      // Autoplay can be refused (e.g. low-power mode): the poster stays.
      v.play().toDart.then((_) {}, onError: (_) {});
      if (!_videoPaused(v)) {
        _playing = true;
        _scheduleNextFrame();
      }
    } else {
      v.pause();
      _stopLoop();
    }
  }

  bool _videoPaused(web.HTMLVideoElement v) => v.paused;

  @override
  void didUpdateWidget(covariant HeroVideo old) {
    super.didUpdateWidget(old);
    if (old.play != widget.play) _sync();
    if (old.alignment != widget.alignment) _drawFrame();
    if (old.cssFilter != widget.cssFilter) _canvas?.style.filter = widget.cssFilter;
  }

  @override
  void dispose() {
    _stopLoop();
    _observer?.disconnect();
    _observer = null;
    final v = _video;
    _video = null;
    _canvas = null;
    _ctx = null;
    if (v != null) {
      v.pause();
      v.removeAttribute('src');
      v.load(); // releases the network stream
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: HtmlElementView.fromTagName(tagName: 'canvas', isVisible: true, onElementCreated: _created),
      );
}
