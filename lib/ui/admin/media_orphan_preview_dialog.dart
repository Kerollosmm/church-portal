import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/media.dart';
import '../widgets/item_image.dart' show MediaImageView, MediaLoader;
import 'admin_strings.dart';
import 'admin_validators.dart' show fmtDate;

/// Opens a self-contained admin preview dialog for an unused media item so
/// owners can inspect the uncropped image, file size, pixel dimensions, and
/// upload date, and toggle whether the photo is selected for deletion.
Future<void> showMediaOrphanPreviewDialog(
  BuildContext context, {
  required MediaListItem item,
  required MediaLoader loader,
  required String formattedSize,
  required bool initialSelected,
  required ValueChanged<bool> onToggleSelected,
}) {
  registerAdminStrings();
  return showDialog<void>(
    context: context,
    builder: (_) => _MediaOrphanPreviewDialog(
      item: item,
      loader: loader,
      formattedSize: formattedSize,
      initialSelected: initialSelected,
      onToggleSelected: onToggleSelected,
    ),
  );
}

class _MediaOrphanPreviewDialog extends StatefulWidget {
  final MediaListItem item;
  final MediaLoader loader;
  final String formattedSize;
  final bool initialSelected;
  final ValueChanged<bool> onToggleSelected;

  const _MediaOrphanPreviewDialog({
    required this.item,
    required this.loader,
    required this.formattedSize,
    required this.initialSelected,
    required this.onToggleSelected,
  });

  @override
  State<_MediaOrphanPreviewDialog> createState() => _MediaOrphanPreviewDialogState();
}

class _MediaOrphanPreviewDialogState extends State<_MediaOrphanPreviewDialog> {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.0;
  static const double _zoomStep = 0.5;

  final TransformationController _controller = TransformationController();
  late bool _selected;
  double _scale = _minScale;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialSelected;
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

  void _toggleSelected() {
    final next = !_selected;
    setState(() => _selected = next);
    widget.onToggleSelected(next);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final item = widget.item;
    final pal = context.pal;
    final screen = MediaQuery.sizeOf(context);
    final maxW = (screen.width - 32).clamp(260.0, 720.0);
    final maxH = (screen.height - 48).clamp(320.0, 680.0);
    final canZoomOut = _scale > _minScale + 0.01;
    final canZoomIn = _scale < _maxScale - 0.01;

    final hasDims = item.w != null && item.h != null;
    final hasDate = item.createdAt != null;

    return Dialog(
      key: const ValueKey('adv-orphan-preview-dialog'),
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('adv_sweepPreviewTitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: pal.primary),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('adv-orphan-preview-close'),
                    style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                    tooltip: context.tr('close'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Container(
                color: pal.surfaceAlt,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: InteractiveViewer(
                        key: const ValueKey('adv-orphan-preview-viewer'),
                        transformationController: _controller,
                        minScale: _minScale,
                        maxScale: _maxScale,
                        child: Center(
                          child: MediaImageView(
                            image: MediaImage.inline(item.id, w: item.w, h: item.h),
                            loader: widget.loader,
                            fit: BoxFit.contain,
                            showRetryOnError: true,
                            placeholder: Center(
                              child: Icon(Icons.image_outlined, size: 48, color: pal.muted),
                            ),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      end: 8,
                      bottom: 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: pal.surface.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: pal.hairline),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: const ValueKey('adv-orphan-preview-zoom-out'),
                              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                              tooltip: context.pick('تصغير الصورة', 'Zoom out'),
                              onPressed: canZoomOut ? () => _setScale(_scale - _zoomStep) : null,
                              icon: const Icon(Icons.zoom_out_rounded),
                            ),
                            IconButton(
                              key: const ValueKey('adv-orphan-preview-zoom-reset'),
                              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                              tooltip: context.pick('إعادة ضبط التكبير', 'Reset zoom'),
                              onPressed: canZoomOut ? () => _setScale(_minScale) : null,
                              icon: const Icon(Icons.restart_alt_rounded),
                            ),
                            IconButton(
                              key: const ValueKey('adv-orphan-preview-zoom-in'),
                              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                              tooltip: context.pick('تكبير الصورة', 'Zoom in'),
                              onPressed: canZoomIn ? () => _setScale(_scale + _zoomStep) : null,
                              icon: const Icon(Icons.zoom_in_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _PreviewMetaChip(
                        label: context.tr(
                          _selected ? 'adv_sweepPreviewSelectedBadge' : 'adv_sweepPreviewKeptBadge',
                        ),
                        alert: _selected,
                      ),
                      _PreviewMetaChip(
                        label: context.tr('adv_sweepPreviewSize', {'size': widget.formattedSize}),
                      ),
                      if (hasDims)
                        _PreviewMetaChip(
                          label: context.tr('adv_sweepPreviewDimensions', {
                            'w': ltrIsolate('${item.w}'),
                            'h': ltrIsolate('${item.h}'),
                          }),
                        ),
                      if (hasDate)
                        _PreviewMetaChip(
                          label: context.tr('adv_sweepPreviewUploaded', {
                            'date': ltrIsolate(fmtDate(item.createdAt!)),
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: () => Navigator.pop(context),
                        child: Text(context.tr('close')),
                      ),
                      FilledButton.icon(
                        key: const ValueKey('adv-orphan-preview-toggle'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: _selected ? pal.surfaceAlt : pal.alert,
                          foregroundColor: _selected ? pal.ink : pal.onAlert,
                        ),
                        onPressed: _toggleSelected,
                        icon: Icon(_selected ? Icons.bookmark_added_outlined : Icons.delete_outline),
                        label: Text(
                          context.tr(_selected ? 'adv_sweepPreviewKeep' : 'adv_sweepPreviewSelect'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewMetaChip extends StatelessWidget {
  final String label;
  final bool alert;

  const _PreviewMetaChip({required this.label, this.alert = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: alert ? context.pal.alert.withValues(alpha: 0.12) : context.pal.surfaceAlt,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: alert ? context.pal.pillForeground(context.pal.alert, alpha: 0.12) : context.pal.ink,
          ),
        ),
      );
}
