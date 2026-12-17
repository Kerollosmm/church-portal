import 'dart:async' show Completer, scheduleMicrotask, unawaited;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/media_repository.dart';
import '../../data/url_image_cache.dart';
import '../../domain/media.dart';
import '../../domain/rules.dart' show toArabicDigits;
import '../../state/providers.dart';

typedef MediaLoader = Future<Uint8List?> Function(String mediaId);
typedef UrlMediaLoader = Future<Uint8List?> Function(String url);
typedef UrlMediaEvictor = Future<void> Function(String url);

/// Top-center portrait crop alignment so uploaded portraits never slice heads.
const Alignment kPortraitAlignment = Alignment(0, -0.6);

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

  /// Alignment within the frame (e.g. [kPortraitAlignment] for portraits).
  final AlignmentGeometry alignment;

  /// Notifies the parent when the image enters or recovers from a load error.
  final ValueChanged<bool>? onErrorChanged;

  /// When true, failed images render an inline retry control instead of a
  /// silent placeholder.
  final bool showRetryOnError;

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
    this.alignment = Alignment.center,
    this.onErrorChanged,
    this.showRetryOnError = false,
  });

  @override
  State<MediaImageView> createState() => _MediaImageViewState();
}

class _MediaImageViewState extends State<MediaImageView> {
  Future<Uint8List?>? _bytes;
  String? _failedRemoteUrl;
  int _retryNonce = 0;
  bool? _lastNotifiedError;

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

  void _notifyError(bool failed) {
    final cb = widget.onErrorChanged;
    if (cb == null || _lastNotifiedError == failed) return;
    _lastNotifiedError = failed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(failed);
    });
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

  void _retry() {
    if (widget.image.isRemote) {
      if (kIsWeb) {
        final provider = _sizedProvider(
          NetworkImage(widget.image.url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
        );
        PaintingBinding.instance.imageCache.evict(provider);
      } else {
        unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(widget.image.url));
      }
    }
    _notifyError(false);
    setState(() {
      _retryNonce++;
      _resolve();
    });
  }

  Widget _buildErrorWidget(BuildContext context) {
    if (!widget.showRetryOnError) return ExcludeSemantics(child: widget.placeholder);
    final pal = context.pal;
    final retryLabel = context.tr('retry');
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 110 || constraints.maxHeight < 96;
        final tiny = constraints.maxWidth < 48 || constraints.maxHeight < 48;
        return Stack(
          key: const Key('imageLoadError'),
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(child: widget.placeholder),
            ColoredBox(
              color: pal.surfaceAlt.withValues(alpha: compact ? 0.72 : 0.88),
              child: Center(
                child: compact
                    ? IconButton(
                        key: const Key('imageRetryButton'),
                        tooltip: retryLabel,
                        onPressed: _retry,
                        padding: tiny ? EdgeInsets.zero : const EdgeInsets.all(8),
                        constraints: tiny ? const BoxConstraints(minWidth: 32, minHeight: 32) : null,
                        icon: Icon(Icons.refresh_rounded, color: pal.primary, size: tiny ? 18 : 22),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.broken_image_outlined, size: 28, color: pal.muted),
                          const SizedBox(height: 4),
                          TextButton.icon(
                            key: const Key('imageRetryButton'),
                            onPressed: _retry,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(retryLabel),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _frame(BuildContext context, Widget child, int? frame, bool wasSync) {
    final label = widget.semanticLabel.isEmpty ? null : widget.semanticLabel;
    if (frame != null || wasSync) _notifyError(false);
    if (wasSync) return _withImageSemantics(label, child);
    return Stack(fit: StackFit.passthrough, children: [
      if (frame == null) Positioned.fill(child: ExcludeSemantics(child: widget.placeholder)),
      AnimatedOpacity(
        opacity: frame == null ? 0 : 1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: frame == null ? ExcludeSemantics(child: child) : _withImageSemantics(label, child),
      ),
    ]);
  }

  Widget _error(BuildContext context, Object error, StackTrace? stack) {
    if (widget.image.isRemote && !kIsWeb) {
      unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(widget.image.url));
    }
    _notifyError(true);
    return _buildErrorWidget(context);
  }

  ImageProvider<Object> _sizedProvider(ImageProvider<Object> base) {
    if (widget.coverCacheSize case final int minSide when minSide > 0) {
      return CoverResizeImage(base, minSide: minSide);
    }
    return ResizeImage.resizeIfNeeded(widget.cacheWidth, widget.cacheHeight, base);
  }

  Widget _withImageSemantics(String? label, Widget child) => label == null
      ? ExcludeSemantics(child: child)
      : Semantics(
          container: true,
          image: true,
          label: label,
          excludeSemantics: true,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    if (widget.image.isRemote && kIsWeb) {
      return KeyedSubtree(
        key: ValueKey('remote-${widget.image.url}-$_retryNonce'),
        child: Image(
          image: _sizedProvider(
            // Hosts without CORS headers still display on the web (<img> fallback).
            NetworkImage(widget.image.url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
          ),
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          alignment: widget.alignment,
          excludeFromSemantics: true,
          frameBuilder: _frame,
          errorBuilder: _error,
        ),
      );
    }
    final future = _bytes;
    if (future == null) return ExcludeSemantics(child: widget.placeholder);
    return FutureBuilder<Uint8List?>(
      key: ValueKey('bytes-$_retryNonce'),
      future: future,
      builder: (context, snap) {
        final data = snap.data;
        if (data == null || data.isEmpty) {
          if (snap.connectionState == ConnectionState.done) {
            if (widget.image.isRemote) _failedRemoteUrl = widget.image.url;
            _notifyError(true);
            return _buildErrorWidget(context);
          }
          return ExcludeSemantics(child: widget.placeholder);
        }
        _failedRemoteUrl = null;
        return Image(
          image: _sizedProvider(MemoryImage(data)),
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          alignment: widget.alignment,
          gaplessPlayback: true,
          excludeFromSemantics: true,
          frameBuilder: _frame,
          errorBuilder: _error,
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

/// Wraps an image widget with tap-to-enlarge lightbox behavior, disabling the
/// lightbox whenever the underlying image reports a load error so broken
/// images never open a dead-end black viewer.
class EnlargeableImage extends StatefulWidget {
  final MediaImage image;
  final MediaLoader? loader;
  final String label;
  final bool enlargeOnTap;
  final bool circle;
  final double radius;
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, ValueChanged<bool> onErrorChanged) builder;

  const EnlargeableImage({
    super.key,
    required this.image,
    required this.label,
    required this.enlargeOnTap,
    required this.builder,
    this.loader,
    this.circle = false,
    this.radius = 0,
    this.onTap,
  });

  @override
  State<EnlargeableImage> createState() => _EnlargeableImageState();
}

class _EnlargeableImageState extends State<EnlargeableImage> {
  bool _failed = false;

  @override
  void didUpdateWidget(covariant EnlargeableImage old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image || old.loader != widget.loader) {
      _failed = false;
    }
  }

  void _onErrorChanged(bool failed) {
    if (mounted && _failed != failed) setState(() => _failed = failed);
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _onErrorChanged);
    if (!widget.enlargeOnTap || _failed) return child;
    return Semantics(
      button: true,
      hint: context.tr('enlargeImage'),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('itemImageTap'),
          customBorder: widget.circle
              ? const CircleBorder()
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(widget.radius)),
          onTap: widget.onTap ??
              () => showImageViewer(context, widget.image, loader: widget.loader, label: widget.label),
          child: child,
        ),
      ),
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

  /// Optional custom tap handler (e.g. opening a multi-photo gallery viewer).
  final VoidCallback? onTap;

  /// Alignment within the frame (use [kPortraitAlignment] for portraits).
  final AlignmentGeometry alignment;

  const ItemImage({
    super.key,
    required this.image,
    required this.placeholder,
    required this.size,
    this.circle = true,
    this.radius = 12,
    this.label = '',
    this.enlargeOnTap = true,
    this.onTap,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final img = image;
    final show = ref.watch(featuresProvider.select((f) => f.showImages));
    if (img == null || !show) return ExcludeSemantics(child: placeholder);
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(img.alt, label, english: !context.isAr);
    final coverCache = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720);
    return EnlargeableImage(
      image: img,
      loader: loader,
      label: alt,
      enlargeOnTap: enlargeOnTap,
      onTap: onTap,
      circle: circle,
      radius: radius,
      builder: (context, onErrorChanged) {
        final framed = SizedBox.square(
          dimension: size,
          child: MediaImageView(
            image: img,
            loader: loader,
            semanticLabel: alt,
            coverCacheSize: coverCache,
            alignment: alignment,
            showRetryOnError: true,
            onErrorChanged: onErrorChanged,
            placeholder: Center(child: placeholder),
          ),
        );
        return circle
            ? ClipOval(child: framed)
            : ClipRRect(borderRadius: BorderRadius.circular(radius), child: framed);
      },
    );
  }
}

/// Full-size view of one image or a swipeable [gallery] (pinch / scroll or
/// single-pointer buttons to zoom, plus next/previous controls & counter).
Future<void> showImageViewer(
  BuildContext context,
  MediaImage image, {
  MediaLoader? loader,
  String label = '',
  List<MediaImage>? gallery,
  List<String>? galleryLabels,
  int initialIndex = 0,
}) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87, // palette-exempt: photo viewer backdrop (neutral on every theme)
      builder: (_) => _ImageViewerDialog(
        images: (gallery != null && gallery.isNotEmpty) ? gallery : [image],
        labels: (gallery != null && gallery.isNotEmpty && galleryLabels != null) ? galleryLabels : [label],
        initialIndex: initialIndex,
        loader: loader,
      ),
    );

class _ImageViewerDialog extends StatefulWidget {
  final List<MediaImage> images;
  final List<String> labels;
  final int initialIndex;
  final MediaLoader? loader;
  const _ImageViewerDialog({
    required this.images,
    required this.labels,
    required this.initialIndex,
    this.loader,
  });

  @override
  State<_ImageViewerDialog> createState() => _ImageViewerDialogState();
}

class _ImageViewerDialogState extends State<_ImageViewerDialog> {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.0;
  static const double _step = 0.5;

  final TransformationController _controller = TransformationController();
  late final PageController _pageController;
  late int _index;
  double _scale = _minScale;

  bool get _hasGallery => widget.images.length > 1;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.images.length - 1);
    _pageController = PageController(initialPage: _index);
    _controller.addListener(_onTransformChanged);
  }

  void _onTransformChanged() {
    final next = _controller.value.getMaxScaleOnAxis().clamp(_minScale, _maxScale);
    if ((next - _scale).abs() > 0.01 && mounted) {
      setState(() => _scale = next);
    }
  }

  void _setScale(double target) {
    final clamped = target.clamp(_minScale, _maxScale);
    _controller.value = Matrix4.diagonal3Values(clamped, clamped, 1);
    if (mounted) setState(() => _scale = clamped);
  }

  void _goToPage(int target) {
    final clamped = target.clamp(0, widget.images.length - 1);
    if (clamped == _index) return;
    _setScale(_minScale);
    _pageController.animateToPage(
      clamped,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPageChanged(int next) {
    if (_scale > _minScale + 0.01) _setScale(_minScale);
    if (mounted && _index != next) setState(() => _index = next);
  }

  String _labelAt(int i) => i < widget.labels.length ? widget.labels[i] : '';

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    _controller.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Widget _buildImageSlide(int i) => InteractiveViewer(
        transformationController: i == _index ? _controller : null,
        minScale: _minScale,
        maxScale: _maxScale,
        child: Center(
          child: MediaImageView(
            image: widget.images[i],
            loader: widget.loader,
            fit: BoxFit.contain,
            semanticLabel: _labelAt(i),
            showRetryOnError: true,
            placeholder: const SizedBox(
              width: 120,
              height: 120,
              child: Icon(Icons.image_outlined, size: 64, color: Colors.white54), // palette-exempt: dark viewer backdrop
            ),
          ),
        ),
      );

  Widget _toolBtn(String key, String tip, IconData icon, VoidCallback? onPressed) => IconButton.filledTonal(
        key: Key(key),
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        tooltip: tip,
        onPressed: onPressed,
        icon: Icon(icon),
      );

  Widget _buildToolbar(BuildContext context) {
    final canZoomOut = _scale > _minScale + 0.01;
    final canZoomIn = _scale < _maxScale - 0.01;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54, // palette-exempt: photo viewer toolbar on dark backdrop
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (_hasGallery) ...[
            _toolBtn('imageViewerPrev', context.pick('الصورة السابقة', 'Previous photo'),
                Icons.navigate_before_rounded, _index > 0 ? () => _goToPage(_index - 1) : null),
            const SizedBox(width: 2),
          ],
          _toolBtn('imageViewerZoomOut', context.pick('تصغير الصورة', 'Zoom out'),
              Icons.zoom_out_rounded, canZoomOut ? () => _setScale(_scale - _step) : null),
          const SizedBox(width: 2),
          _toolBtn('imageViewerZoomReset', context.pick('إعادة ضبط التكبير', 'Reset zoom'),
              Icons.restart_alt_rounded, canZoomOut ? () => _setScale(_minScale) : null),
          const SizedBox(width: 2),
          _toolBtn('imageViewerZoomIn', context.pick('تكبير الصورة', 'Zoom in'),
              Icons.zoom_in_rounded, canZoomIn ? () => _setScale(_scale + _step) : null),
          if (_hasGallery) ...[
            const SizedBox(width: 2),
            _toolBtn('imageViewerNext', context.pick('الصورة التالية', 'Next photo'),
                Icons.navigate_next_rounded, _index < widget.images.length - 1 ? () => _goToPage(_index + 1) : null),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final zoomed = _scale > _minScale + 0.01;
    final content = _hasGallery
        ? PageView.builder(
            key: const Key('imageViewerPageView'),
            controller: _pageController,
            physics: zoomed ? const NeverScrollableScrollPhysics() : null,
            itemCount: widget.images.length,
            onPageChanged: _onPageChanged,
            itemBuilder: (_, i) => _buildImageSlide(i),
          )
        : _buildImageSlide(0);
    final rawCounter = '${_index + 1} / ${widget.images.length}';
    final counterText = context.isAr ? toArabicDigits(rawCounter) : rawCounter;
    return CallbackShortcuts(
      bindings: _hasGallery
          ? {
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _goToPage(_index + (isRtl ? 1 : -1)),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () => _goToPage(_index + (isRtl ? -1 : 1)),
            }
          : const {},
      child: Focus(
        autofocus: true,
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(16),
          child: Stack(children: [
            content,
            if (_hasGallery)
              PositionedDirectional(
                top: 8, start: 8,
                child: Semantics(
                  liveRegion: true,
                  child: DecoratedBox(
                    key: const Key('imageViewerCounter'),
                    decoration: BoxDecoration(
                      color: Colors.black54, // palette-exempt: photo viewer counter pill on dark backdrop
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: Text(counterText,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)), // palette-exempt: photo viewer counter text on dark backdrop
                    ),
                  ),
                ),
              ),
            PositionedDirectional(
              top: 0, end: 0,
              child: IconButton.filled(
                key: const Key('imageViewerClose'),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                tooltip: context.tr('close'),
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            Positioned(left: 0, right: 0, bottom: 8, child: Center(child: _buildToolbar(context))),
          ]),
        ),
      ),
    );
  }
}
