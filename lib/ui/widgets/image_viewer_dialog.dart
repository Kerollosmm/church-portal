import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../domain/media.dart';
import '../../domain/rules.dart' show toArabicDigits;
import 'item_image.dart' show MediaImageView, MediaLoader;

/// Opens the full-screen photo lightbox dialog for a single image or gallery.
///
/// Loaded on demand from `item_image.dart` via `runDeferredAction` so
/// `InteractiveViewer` and `PageView.builder` stay out of the main web bundle.
Future<void> showImageViewerDialog(
  BuildContext context,
  ({
    List<MediaImage> images,
    List<String> labels,
    int initialIndex,
    MediaLoader? loader,
  }) data,
) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87, // palette-exempt: photo viewer backdrop (neutral on every theme)
      builder: (_) => _ImageViewerDialog(
        images: data.images,
        labels: data.labels,
        initialIndex: data.initialIndex,
        loader: data.loader,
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
