import 'dart:async' show Completer, scheduleMicrotask, unawaited;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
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

  /// Optional decode height cap in physical pixels.
  final int? cacheHeight;

  /// Optional shorter-edge decode target in physical pixels for `BoxFit.cover`
  /// square slots, preventing landscape or portrait upscaling.
  final int? coverCacheSize;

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
    this.cacheHeight,
    this.coverCacheSize,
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
    if (wasSync) return ExcludeSemantics(child: child);
    return ExcludeSemantics(
      child: Stack(fit: StackFit.passthrough, children: [
        if (frame == null) Positioned.fill(child: widget.placeholder),
        AnimatedOpacity(
          opacity: frame == null ? 0 : 1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          child: child,
        ),
      ]),
    );
  }

  Widget _error(BuildContext context, Object error, StackTrace? stack) {
    if (widget.image.isRemote && !kIsWeb) {
      unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(widget.image.url));
    }
    return ExcludeSemantics(child: widget.placeholder);
  }

  ImageProvider<Object> _sizedProvider(ImageProvider<Object> base) {
    if (widget.coverCacheSize case final int minSide when minSide > 0) {
      return CoverResizeImage(base, minSide: minSide);
    }
    return ResizeImage.resizeIfNeeded(widget.cacheWidth, widget.cacheHeight, base);
  }

  Widget _withImageSemantics(String? label, Widget child) => label == null
      ? child
      : Semantics(
          container: true,
          image: true,
          label: label,
          excludeSemantics: true,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    final label = widget.semanticLabel.isEmpty ? null : widget.semanticLabel;
    if (widget.image.isRemote && kIsWeb) {
      return _withImageSemantics(
        label,
        Image(
          image: _sizedProvider(
            // Hosts without CORS headers still display on the web (<img> fallback).
            NetworkImage(widget.image.url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
          ),
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          excludeFromSemantics: true,
          frameBuilder: _frame,
          errorBuilder: _error,
        ),
      );
    }
    final future = _bytes;
    if (future == null) return ExcludeSemantics(child: widget.placeholder);
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snap) {
        final data = snap.data;
        if (data == null || data.isEmpty) {
          if (widget.image.isRemote && snap.connectionState == ConnectionState.done) {
            _failedRemoteUrl = widget.image.url;
          }
          return ExcludeSemantics(child: widget.placeholder);
        }
        _failedRemoteUrl = null;
        return _withImageSemantics(
          label,
          Image(
            image: _sizedProvider(MemoryImage(data)),
            key: widget.keyed ? const Key('itemImage') : null,
            fit: widget.fit,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            frameBuilder: _frame,
            errorBuilder: _error,
          ),
        );
      },
    );
  }
}

class _CoverResizeKey {
  const _CoverResizeKey(this.innerKey, this.minSide);
  final Object innerKey;
  final int minSide;

  @override
  bool operator ==(Object other) =>
      other is _CoverResizeKey && other.innerKey == innerKey && other.minSide == minSide;

  @override
  int get hashCode => Object.hash(innerKey, minSide);
}

/// Decodes [imageProvider] preserving aspect ratio so the shorter edge is at
/// least [minSide] physical pixels (never upscaling past intrinsic bounds).
@visibleForTesting
class CoverResizeImage extends ImageProvider<Object> {
  const CoverResizeImage(this.imageProvider, {required this.minSide});

  final ImageProvider<Object> imageProvider;
  final int minSide;

  /// Computes the target decode size for [BoxFit.cover] square slots.
  static ui.TargetImageSize targetSize(int intrinsicWidth, int intrinsicHeight, int minSide) {
    if (intrinsicWidth <= 0 || intrinsicHeight <= 0 || minSide <= 0) {
      return const ui.TargetImageSize();
    }
    if (intrinsicWidth >= intrinsicHeight) {
      return ui.TargetImageSize(height: math.min(minSide, intrinsicHeight));
    }
    return ui.TargetImageSize(width: math.min(minSide, intrinsicWidth));
  }

  @override
  Future<Object> obtainKey(ImageConfiguration configuration) {
    Completer<Object>? completer;
    SynchronousFuture<Object>? result;
    imageProvider.obtainKey(configuration).then((Object key) {
      if (completer == null) {
        result = SynchronousFuture<Object>(_CoverResizeKey(key, minSide));
      } else {
        completer.complete(_CoverResizeKey(key, minSide));
      }
    }, onError: (Object error, StackTrace stack) {
      completer?.completeError(error, stack);
    });
    if (result != null) return result!;
    completer = Completer<Object>();
    return completer.future;
  }

  @override
  ImageStreamCompleter loadImage(Object key, ImageDecoderCallback decode) {
    final coverKey = key as _CoverResizeKey;
    Future<ui.Codec> decodeCover(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) =>
        decode(buffer, getTargetSize: (iw, ih) => targetSize(iw, ih, minSide));

    final completer = imageProvider.loadImage(coverKey.innerKey, decodeCover);
    completer.addEphemeralErrorListener((Object _, StackTrace? _) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(coverKey));
    });
    return completer;
  }

  @override
  bool operator ==(Object other) =>
      other is CoverResizeImage && other.imageProvider == imageProvider && other.minSide == minSide;

  @override
  int get hashCode => Object.hash(imageProvider, minSide);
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
    if (img == null || !show) return ExcludeSemantics(child: placeholder);
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(img.alt, label, english: !context.isAr);
    final coverCache = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720);
    final framed = SizedBox.square(
      dimension: size,
      child: MediaImageView(
        image: img,
        loader: loader,
        semanticLabel: alt,
        coverCacheSize: coverCache,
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
