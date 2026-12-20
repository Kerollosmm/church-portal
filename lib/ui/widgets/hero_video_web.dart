import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/content_ready.dart';
import 'hero_feather.dart';

/// Muted looping background video (web): direct hardware-composited `<video>`
/// platform view (`object-fit: cover`, CSS `object-position`, feather mask, and
/// theme filter, faded in on `playing`). Mounted by `HeroStage` only on desktop
/// web after the post-quiet idle window while visible in the viewport so the
/// still poster remains the LCP element and mobile web never requests the mp4.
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
  web.HTMLVideoElement? _video;
  bool _hasSource = false;

  static String _objectPosition(Alignment a) =>
      '${((a.x + 1) * 50).toStringAsFixed(1)}% ${((a.y + 1) * 50).toStringAsFixed(1)}%';

  void _created(Object o) {
    final v = o as web.HTMLVideoElement;
    _video = v;
    final mask = BottomFeather.cssMask;
    final pos = _objectPosition(widget.alignment);
    v
      ..className = 'hk-video'
      ..muted = true
      ..defaultMuted = true
      ..loop = true
      ..autoplay = false
      ..preload = 'auto'
      ..playsInline = true
      ..disablePictureInPicture = true
      ..setAttribute('muted', '')
      ..setAttribute('playsinline', '')
      ..setAttribute('webkit-playsinline', '')
      ..setAttribute('disablepictureinpicture', '')
      ..setAttribute('aria-hidden', 'true')
      ..setAttribute('tabindex', '-1')
      ..style.cssText = 'width:100%;height:100%;display:block;object-fit:cover;object-position:$pos;'
          'pointer-events:none;background:transparent;opacity:0;transition:opacity 1.2s ease-out;'
          'filter:${widget.cssFilter};-webkit-mask-image:$mask;mask-image:$mask;';
    v.addEventListener(
      'playing',
      ((web.Event _) {
        if (identical(_video, v)) v.style.opacity = '1';
      }).toJS,
    );

    ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) {
      if (!identical(_video, v)) return; // disposed meanwhile
      v.src = ui_web.assetManager.getAssetUrl(widget.asset);
      _hasSource = true;
      _sync();
    });
  }

  void _sync() {
    final v = _video;
    if (v == null || !_hasSource) return;
    if (widget.play) {
      // Autoplay can be refused (e.g. low-power mode): the poster stays.
      v.play().toDart.then((_) {}, onError: (_) {});
    } else {
      v.pause();
    }
  }

  @override
  void didUpdateWidget(covariant HeroVideo old) {
    super.didUpdateWidget(old);
    final v = _video;
    if (old.asset != widget.asset && v != null && _hasSource) {
      v.style.opacity = '0';
      v.src = ui_web.assetManager.getAssetUrl(widget.asset);
      _sync();
    } else if (old.play != widget.play) {
      _sync();
    }
    if (old.alignment != widget.alignment) {
      v?.style.objectPosition = _objectPosition(widget.alignment);
    }
    if (old.cssFilter != widget.cssFilter) {
      v?.style.filter = widget.cssFilter;
    }
  }

  @override
  void dispose() {
    final v = _video;
    _video = null;
    if (v != null) {
      v.pause();
      v.removeAttribute('src');
      v.load(); // releases the network stream
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: HtmlElementView.fromTagName(tagName: 'video', isVisible: true, onElementCreated: _created),
      );
}
