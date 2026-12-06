import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../data/media_repository.dart';
import '../../data/url_image_cache.dart';
import '../../domain/media.dart';
import '../../state/providers.dart';

typedef MediaLoader = Future<Uint8List?> Function(String mediaId);
typedef UrlMediaLoader = Future<Uint8List?> Function(String url);
typedef UrlMediaEvictor = Future<void> Function(String url);

/// Renders a [MediaImage]: network (or native LRU disk cache via [UrlImageCache]
/// off-web) for url/storage images, lazily fetched + cached bytes for inline
/// (`media/{id}`) images. Shows [placeholder] while loading and on any error,
/// and fades the picture in.
class MediaImageView extends StatefulWidget {
  final MediaImage image;
  final MediaLoader? loader;
  final UrlMediaLoader? urlLoader;
  final UrlMediaEvictor? urlEvictor;
  final Widget placeholder;
  final BoxFit fit;
  final String semanticLabel;
  final MediaCache? cache;

  /// Key the picture `itemImage` (tests / automation). Off for decorative
  /// copies such as a cover's blurred backdrop.
  final bool keyed;

  /// Optional decode width cap in physical pixels to avoid full-resolution decode.
  final int? cacheWidth;

  const MediaImageView({
    super.key,
    required this.image,
    required this.placeholder,
    this.loader,
    this.urlLoader,
    this.urlEvictor,
    this.fit = BoxFit.cover,
    this.semanticLabel = '',
    this.cache,
    this.keyed = true,
    this.cacheWidth,
  });

  @override
  State<MediaImageView> createState() => _MediaImageViewState();
}

class _MediaImageViewState extends State<MediaImageView> {
  Future<Uint8List?>? _bytes;
  String? _failedRemoteUrl;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant MediaImageView old) {
    super.didUpdateWidget(old);
    final retryFailedRemote = widget.image.isRemote && _failedRemoteUrl == widget.image.url;
    if (old.image != widget.image ||
        old.loader != widget.loader ||
        old.urlLoader != widget.urlLoader ||
        retryFailedRemote) {
      _resolve();
    }
  }

  void _resolve() {
    _failedRemoteUrl = null;
    if (widget.image.isRemote) {
      _bytes = kIsWeb ? null : (widget.urlLoader ?? UrlImageCache.instance.get)(widget.image.url);
      return;
    }
    final id = widget.image.ownedMediaId;
    final loader = widget.loader;
    _bytes = (id == null || loader == null) ? null : (widget.cache ?? MediaCache.instance).get(id, loader);
  }

  Widget _frame(BuildContext context, Widget child, int? frame, bool wasSync) {
    if (wasSync) return child;
    return Stack(fit: StackFit.passthrough, children: [
      if (frame == null) Positioned.fill(child: widget.placeholder),
      AnimatedOpacity(
        opacity: frame == null ? 0 : 1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: child,
      ),
    ]);
  }

  Widget _error(BuildContext context, Object error, StackTrace? stack) {
    if (widget.image.isRemote && !kIsWeb) {
      unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(widget.image.url));
    }
    return widget.placeholder;
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.semanticLabel.isEmpty ? null : widget.semanticLabel;
    if (widget.image.isRemote && kIsWeb) {
      return Image.network(
        widget.image.url,
        key: widget.keyed ? const Key('itemImage') : null,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        semanticLabel: label,
        excludeFromSemantics: label == null,
        // Hosts without CORS headers still display on the web (<img> fallback).
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        frameBuilder: _frame,
        errorBuilder: _error,
      );
    }
    final future = _bytes;
    if (future == null) return widget.placeholder;
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snap) {
        final data = snap.data;
        if (data == null || data.isEmpty) {
          if (widget.image.isRemote && snap.connectionState == ConnectionState.done) {
            _failedRemoteUrl = widget.image.url;
          }
          return widget.placeholder;
        }
        _failedRemoteUrl = null;
        return Image.memory(
          data,
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          semanticLabel: label,
          excludeFromSemantics: label == null,
          frameBuilder: _frame,
          errorBuilder: _error,
        );
      },
    );
  }
}

/// Avatar / thumbnail for a content card. With no image (or images switched
/// off in /admin → Sections → Images) it is exactly [placeholder], so cards
/// keep their current look.
class ItemImage extends ConsumerWidget {
  final MediaImage? image;
  final Widget placeholder;
  final double size;
  final bool circle;
  final double radius;

  /// Accessible description (falls back to the image's alt text).
  final String label;

  /// Tap opens a larger view.
  final bool enlargeOnTap;

  const ItemImage({
    super.key,
    required this.image,
    required this.placeholder,
    required this.size,
    this.circle = true,
    this.radius = 12,
    this.label = '',
    this.enlargeOnTap = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final img = image;
    final show = ref.watch(featuresProvider.select((f) => f.showImages));
    if (img == null || !show) return placeholder;
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(img.alt, label, english: !context.isAr);
    final cacheW = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720);
    final framed = SizedBox.square(
      dimension: size,
      child: MediaImageView(
        image: img,
        loader: loader,
        semanticLabel: alt,
        cacheWidth: cacheW,
        placeholder: Center(child: placeholder),
      ),
    );
    final clipped = circle
        ? ClipOval(child: framed)
        : ClipRRect(borderRadius: BorderRadius.circular(radius), child: framed);
    if (!enlargeOnTap) return clipped;
    return Semantics(
      button: true,
      hint: context.tr('enlargeImage'),
      child: InkWell(
        key: const Key('itemImageTap'),
        customBorder: circle ? const CircleBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        onTap: () => showImageViewer(context, img, loader: loader, label: alt),
        child: clipped,
      ),
    );
  }
}

/// Full-size view of an image (pinch / scroll to zoom).
Future<void> showImageViewer(BuildContext context, MediaImage image, {MediaLoader? loader, String label = ''}) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87, // palette-exempt: photo viewer backdrop (neutral on every theme)
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(children: [
          InteractiveViewer(
            maxScale: 4,
            child: Center(
              child: MediaImageView(
                image: image,
                loader: loader,
                fit: BoxFit.contain,
                semanticLabel: label,
                placeholder: const SizedBox(
                    width: 120, height: 120, child: Icon(Icons.image_outlined, size: 64, color: Colors.white54)), // palette-exempt: on the black viewer backdrop
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 0,
            child: IconButton.filled(
              tooltip: ctx.tr('close'),
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close),
            ),
          ),
        ]),
      ),
    );
