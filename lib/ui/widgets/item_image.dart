import 'dart:async' show Completer, Timer, scheduleMicrotask, unawaited;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/media_url.dart';
import '../../core/theme.dart';
import '../../data/media_repository.dart';
import '../../data/url_image_cache.dart';
import '../../domain/media.dart';
import '../../state/providers.dart';
import 'deferred_action.dart';
import 'image_viewer_dialog.dart' deferred as viewer;
import 'poster_system.dart' show FocusRingInkWell;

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

  /// Optional timeout after which an image that has not produced a frame
  /// transitions to the error placeholder. Defaults to 12 seconds for remote
  /// images so stalled URLs never stay stuck on a loading state.
  final Duration? loadTimeout;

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
    this.loadTimeout,
  });

  @override
  State<MediaImageView> createState() => _MediaImageViewState();
}

class _MediaImageViewState extends State<MediaImageView> with SingleTickerProviderStateMixin {
  static const Duration _defaultRemoteTimeout = Duration(seconds: 12);

  late final AnimationController _fadeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  late final CurvedAnimation _fadeAnim = CurvedAnimation(
    parent: _fadeCtrl,
    curve: Curves.easeOut,
  );
  bool _frameShown = false;
  bool _inSyncSnap = false;
  Future<Uint8List?>? _bytes;
  String? _failedRemoteUrl;
  String? _failedInlineMediaId;
  String? _activeRemoteUrl;
  bool _fallbackToOriginalUrl = false;
  bool _fallbackScheduled = false;
  int _retryNonce = 0;
  bool? _lastNotifiedError;
  bool _timedOut = false;
  Timer? _loadTimer;

  @override
  void initState() {
    super.initState();
    _fadeCtrl.addStatusListener(_onFadeStatus);
    _resolve();
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_inSyncSnap) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _fadeCtrl.removeStatusListener(_onFadeStatus);
    _fadeAnim.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  void _cancelLoadTimer() {
    _loadTimer?.cancel();
    _loadTimer = null;
  }

  void _startLoadTimerIfNeeded() {
    _cancelLoadTimer();
    final timeout = widget.loadTimeout ?? (widget.image.isRemote && kIsWeb ? _defaultRemoteTimeout : null);
    if (timeout == null) return;
    _loadTimer = Timer(timeout, () {
      _loadTimer = null;
      if (!mounted || _timedOut) return;
      if (_isUsingDownscaledUrl) {
        setState(() {
          _fallbackToOriginalUrl = true;
          _resolve(preserveFallback: true);
        });
        return;
      }
      _notifyError(true);
      setState(() => _timedOut = true);
    });
  }

  int? get _targetPhysicalPx {
    int? target;
    for (final v in [widget.coverCacheSize, widget.cacheWidth, widget.cacheHeight]) {
      if (v != null && v > 0 && (target == null || v > target)) {
        target = v;
      }
    }
    return target;
  }

  String get _originalRemoteUrl => resolveMediaUrl(widget.image.url);

  String get _downscaledRemoteUrl =>
      downscaleYoutubeThumbnailUrl(_originalRemoteUrl, targetPhysicalPx: _targetPhysicalPx);

  bool get _isUsingDownscaledUrl => !_fallbackToOriginalUrl && _downscaledRemoteUrl != _originalRemoteUrl;

  String get _resolvedRemoteUrl => _fallbackToOriginalUrl ? _originalRemoteUrl : _downscaledRemoteUrl;

  void _resetFallbackState() {
    _fallbackToOriginalUrl = false;
    _fallbackScheduled = false;
  }

  void _triggerOriginalUrlFallback() {
    if (_fallbackToOriginalUrl || _fallbackScheduled || !_isUsingDownscaledUrl) return;
    _fallbackScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fallbackScheduled = false;
      if (!mounted || _fallbackToOriginalUrl) return;
      setState(() {
        _fallbackToOriginalUrl = true;
        _resolve(preserveFallback: true);
      });
    });
  }

  @override
  void didUpdateWidget(covariant MediaImageView old) {
    super.didUpdateWidget(old);
    final cacheTargetChanged = old.cacheWidth != widget.cacheWidth ||
        old.cacheHeight != widget.cacheHeight ||
        old.coverCacheSize != widget.coverCacheSize;
    final ownedId = widget.image.ownedMediaId;
    final retryFailedInline = !widget.image.isRemote && ownedId != null && _failedInlineMediaId == ownedId;
    if (old.image != widget.image ||
        old.loader != widget.loader ||
        old.urlLoader != widget.urlLoader) {
      if (retryFailedInline) _retryNonce++;
      _resolve();
    } else if (cacheTargetChanged) {
      _resetFallbackState();
      if (widget.image.isRemote && _activeRemoteUrl != _resolvedRemoteUrl) {
        _resolve();
      } else if (retryFailedInline) {
        _retryNonce++;
        _resolve();
      } else {
        _resetFade();
      }
    } else if (widget.image.isRemote && _failedRemoteUrl == _resolvedRemoteUrl) {
      _resolve();
    } else if (retryFailedInline) {
      _retryNonce++;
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

  void _resetFade() {
    _frameShown = false;
    _fadeCtrl.value = 0;
  }

  void _resolve({bool preserveFallback = false}) {
    if (!preserveFallback) _resetFallbackState();
    _failedRemoteUrl = null;
    _failedInlineMediaId = null;
    _timedOut = false;
    _resetFade();
    _startLoadTimerIfNeeded();
    if (widget.image.isRemote) {
      final url = _resolvedRemoteUrl;
      _activeRemoteUrl = url;
      _bytes = kIsWeb ? null : (widget.urlLoader ?? UrlImageCache.instance.get)(url);
      return;
    }
    _activeRemoteUrl = null;
    final id = widget.image.ownedMediaId;
    final loader = widget.loader;
    _bytes = (id == null || loader == null) ? null : (widget.cache ?? MediaCache.instance).get(id, loader);
  }

  void _evictRemoteUrl(String url) {
    if (kIsWeb) {
      final provider = _sizedProvider(
        NetworkImage(url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
      );
      PaintingBinding.instance.imageCache.evict(provider);
    } else {
      unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(url));
    }
  }

  void _retry() {
    if (widget.image.isRemote) {
      final url = _resolvedRemoteUrl;
      _evictRemoteUrl(url);
      final downscaled = _downscaledRemoteUrl;
      if (downscaled != url) _evictRemoteUrl(downscaled);
    } else {
      final id = widget.image.ownedMediaId;
      if (id != null) {
        (widget.cache ?? MediaCache.instance).evict(id);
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
    final poster = pal.poster;
    final retryLabel = context.tr('retry');
    final fallbackFill = pal.dark
        ? pal.surfaceAlt
        : Color.alphaBlend(poster.gold.withValues(alpha: 0.12), poster.parchmentSurface);
    final borderColor = (pal.dark ? pal.controlBorder : poster.goldBorder).withValues(alpha: 0.70);
    final buttonBg = pal.dark ? pal.surface : poster.parchmentSurface;
    final buttonFg = pal.dark ? pal.ink : readableOn(pal.primary, [buttonBg]);
    final placeholderIconColor = pal.dark
        ? pal.muted.withValues(alpha: 0.55)
        : poster.gold.withValues(alpha: 0.55);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 110 || constraints.maxHeight < 96;
        final tinyWidth = constraints.hasBoundedWidth && constraints.maxWidth < 48;
        final tinyHeight = constraints.hasBoundedHeight && constraints.maxHeight < 48;
        Widget retryButton = IconButton(
          key: const Key('imageRetryButton'),
          tooltip: retryLabel,
          onPressed: _retry,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: buttonBg,
            foregroundColor: buttonFg,
            side: BorderSide(color: borderColor, width: kPosterBorderWidth),
            shape: const CircleBorder(),
          ),
          icon: Icon(Icons.refresh_rounded, color: buttonFg, size: 22),
        );
        if (tinyWidth || tinyHeight) {
          retryButton = OverflowBox(
            minWidth: tinyWidth ? 48 : null,
            maxWidth: tinyWidth ? 48 : null,
            minHeight: tinyHeight ? 48 : null,
            maxHeight: tinyHeight ? 48 : null,
            child: retryButton,
          );
        }
        return Stack(
          key: const Key('imageLoadError'),
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(child: widget.placeholder),
            DecoratedBox(
              decoration: BoxDecoration(
                color: fallbackFill,
                borderRadius: BorderRadius.circular(kIconTileRadius),
                border: Border.all(color: borderColor, width: kPosterBorderWidth),
              ),
              child: Center(
                child: compact
                    ? retryButton
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: Icon(Icons.image_outlined, size: 32, color: placeholderIconColor),
                          ),
                          const SizedBox(height: 6),
                          retryButton,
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
    if (frame != null || wasSync) {
      _cancelLoadTimer();
      _notifyError(false);
    }
    if (wasSync) {
      if (_fadeCtrl.value != 1) {
        _inSyncSnap = true;
        _fadeCtrl.value = 1;
        _inSyncSnap = false;
      }
      _frameShown = true;
      return _withImageSemantics(label, child);
    }
    if (frame != null && !_frameShown) {
      _frameShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _fadeCtrl.value < 1) {
          _fadeCtrl.forward();
        }
      });
    }
    final showPlaceholder = frame == null || !_fadeCtrl.isCompleted;
    final content = frame == null ? ExcludeSemantics(child: child) : _withImageSemantics(label, child);
    if (!showPlaceholder) return content;
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(child: ExcludeSemantics(child: widget.placeholder)),
      content,
    ]);
  }

  Widget _error(BuildContext context, Object error, StackTrace? stack) {
    _cancelLoadTimer();
    if (widget.image.isRemote && !kIsWeb) {
      unawaited((widget.urlEvictor ?? UrlImageCache.instance.evict)(_resolvedRemoteUrl));
    } else if (!widget.image.isRemote) {
      final id = widget.image.ownedMediaId;
      if (id != null) {
        (widget.cache ?? MediaCache.instance).evict(id);
        _failedInlineMediaId = id;
      }
    }
    if (widget.image.isRemote && _isUsingDownscaledUrl) {
      _triggerOriginalUrlFallback();
      return ExcludeSemantics(child: widget.placeholder);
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
    if (_timedOut) return _buildErrorWidget(context);
    if (widget.image.isRemote && kIsWeb) {
      final url = _resolvedRemoteUrl;
      return KeyedSubtree(
        key: ValueKey('remote-$url-$_retryNonce'),
        child: Image(
          image: _sizedProvider(
            // Hosts without CORS headers still display on the web (<img> fallback).
            NetworkImage(url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
          ),
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          alignment: widget.alignment,
          opacity: _fadeAnim,
          excludeFromSemantics: true,
          frameBuilder: _frame,
          errorBuilder: _error,
        ),
      );
    }
    final future = _bytes;
    if (future == null) return ExcludeSemantics(child: widget.placeholder);
    final mediaKey = widget.image.isRemote
        ? 'r:${_activeRemoteUrl ?? ''}'
        : 'i:${widget.image.ownedMediaId ?? ''}';
    return FutureBuilder<Uint8List?>(
      key: ValueKey('bytes-$mediaKey-$_retryNonce'),
      future: future,
      builder: (context, snap) {
        final data = snap.data;
        if (data == null || data.isEmpty) {
          if (snap.connectionState == ConnectionState.done) {
            _cancelLoadTimer();
            if (widget.image.isRemote && _isUsingDownscaledUrl) {
              _triggerOriginalUrlFallback();
              return ExcludeSemantics(child: widget.placeholder);
            }
            if (widget.image.isRemote) {
              _failedRemoteUrl = _resolvedRemoteUrl;
            } else {
              final id = widget.image.ownedMediaId;
              if (id != null) _failedInlineMediaId = id;
            }
            _notifyError(true);
            return _buildErrorWidget(context);
          }
          return ExcludeSemantics(child: widget.placeholder);
        }
        _cancelLoadTimer();
        _failedRemoteUrl = null;
        _failedInlineMediaId = null;
        return Image(
          image: _sizedProvider(MemoryImage(data)),
          key: widget.keyed ? const Key('itemImage') : null,
          fit: widget.fit,
          alignment: widget.alignment,
          gaplessPlayback: true,
          opacity: _fadeAnim,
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
        child: FocusRingInkWell(
          inkWellKey: const Key('itemImageTap'),
          customBorder: widget.circle ? const CircleBorder() : null,
          borderRadius: widget.circle ? null : BorderRadius.circular(widget.radius),
          focusBorderColor: context.pal.primary,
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

/// Preloads the deferred image-viewer chunk outside `FakeAsync` test zones
/// so Dart VM deferred loading completes reliably across widget tests.
@visibleForTesting
Future<void> preloadImageViewerForTest() => viewer.loadLibrary();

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
}) {
  final hasGallery = gallery != null && gallery.isNotEmpty;
  final images = hasGallery ? gallery : [image];
  final labels = (hasGallery && galleryLabels != null) ? galleryLabels : [label];
  return runDeferredAction(
    context: context,
    loadLibrary: viewer.loadLibrary,
    source: 'image_viewer_dialog',
    guardKey: 'image_viewer_dialog',
    onLoaded: () => viewer.showImageViewerDialog(
      context,
      (images: images, labels: labels, initialIndex: initialIndex, loader: loader),
    ),
  );
}
