import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'map_embed.dart';

/// One registered view type per distinct embed URL (collision-free: the
/// type is derived from a counter, not the URL's hash).
final Map<String, String> _viewTypes = {};
final Map<String, web.HTMLIFrameElement> _iframes = {};

/// Web: keyless Google Maps iframe embed, deferred until the visitor explicitly
/// unlocks [MapInteractionGuard]. While locked, only the pure-Flutter [fallback]
/// facade is mounted so CanvasKit does not allocate an overlay canvas or load
/// third-party Google Maps scripts during page scroll.
Widget buildMapView(BuildContext context, String embedUrl, Widget fallback) {
  final poster = context.pal.poster;
  return MapInteractionGuard(
    resetToken: embedUrl,
    onActiveChanged: (active) => _syncIframeInteraction(embedUrl, active),
    activeChildBuilder: (activeContext) => _buildActiveMapView(activeContext, embedUrl, fallback),
    child: DecoratedBox(
      key: const Key('mapLazyBackdrop'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            poster.parchmentSurface,
            Color.alphaBlend(poster.gold.withValues(alpha: 0.14), poster.parchmentSurface),
            Color.alphaBlend(poster.gold.withValues(alpha: 0.24), poster.parchmentSurface),
          ],
          stops: const [0.0, 0.58, 1.0],
        ),
        border: Border(bottom: BorderSide(color: poster.goldBorder.withValues(alpha: 0.55), width: kPosterBorderWidth)),
      ),
    ),
  );
}

void _syncIframeInteraction(String embedUrl, bool active) {
  final viewType = _viewTypes[embedUrl];
  final iframe = viewType == null ? null : _iframes[viewType];
  if (iframe == null) return;
  iframe.style.pointerEvents = active ? 'auto' : 'none';
  iframe.style.touchAction = active ? 'auto' : 'pan-y';
  iframe.tabIndex = active ? 0 : -1;
}

Widget _buildActiveMapView(BuildContext context, String embedUrl, Widget fallback) {
  final mapTitle = context.pick('خريطة موقع الكنيسة', 'Church location map');
  var isNew = false;
  final viewType = _viewTypes.putIfAbsent(embedUrl, () {
    isNew = true;
    return 'church-map-${_viewTypes.length}';
  });
  if (isNew) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int id) {
      final iframe = web.HTMLIFrameElement()
        ..src = embedUrl
        ..title = mapTitle
        ..referrerPolicy = 'no-referrer-when-downgrade'
        ..loading = 'lazy'
        ..allowFullscreen = true
        ..setAttribute('credentialless', '');
      iframe.style
        ..border = '0'
        ..position = 'absolute'
        ..top = '0'
        ..left = '0'
        ..right = '0'
        ..bottom = '0'
        ..width = '100%'
        ..height = '100%'
        ..pointerEvents = 'auto'
        ..touchAction = 'auto';
      iframe.tabIndex = 0;
      _iframes[viewType] = iframe;
      return iframe;
    });
  } else {
    _iframes[viewType]?.title = mapTitle;
  }
  return Stack(fit: StackFit.expand, children: [
    fallback,
    HtmlElementView(viewType: viewType),
  ]);
}
