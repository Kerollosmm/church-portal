import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/media_repository.dart';
import '../../domain/media.dart';
import '../../domain/media_audit.dart';
import '../widgets/item_image.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';

/// Opens a responsive paginated picker listing uploaded `media/` images (12 per
/// page) and hydrating [MediaCache] on load. Returns the selected item or null.
Future<MediaListItem?> showMediaPickerDialog(
  BuildContext context, {
  required MediaRepository media,
  int pageSize = 12,
  String? currentDocPath,
  DateTime Function()? clock,
}) =>
    showDialog<MediaListItem>(
      context: context,
      builder: (_) => MediaPickerDialog(
        media: media,
        pageSize: pageSize,
        currentDocPath: currentDocPath,
        clock: clock,
      ),
    );

class MediaPickerDialog extends StatefulWidget {
  final MediaRepository media;
  final int pageSize;
  final String? currentDocPath;
  final DateTime Function()? clock;

  const MediaPickerDialog({
    super.key,
    required this.media,
    this.pageSize = 12,
    this.currentDocPath,
    this.clock,
  });

  @override
  State<MediaPickerDialog> createState() => _MediaPickerDialogState();
}

class _MediaPickerDialogState extends State<MediaPickerDialog> {
  final List<MediaListItem> _items = [];
  String? _nextCursor;
  bool _hasMore = false;
  bool _loadingInitial = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPage(reset: true);
  }

  Future<void> _loadPage({required bool reset}) async {
    if (reset) {
      setState(() {
        _loadingInitial = true;
        _error = null;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() {
        _loadingMore = true;
        _error = null;
      });
    }

    try {
      final now = (widget.clock?.call() ?? DateTime.now()).toUtc();
      var cursor = reset ? null : _nextCursor;
      var hasMore = false;
      final fetched = <MediaListItem>[];
      // Skip unsettled recent uploads; if an entire page is filtered out,
      // advance a few pages automatically so older library photos still appear.
      for (var attempt = 0; attempt < 5; attempt++) {
        final page = await widget.media.listPage(
          limit: widget.pageSize,
          startAfterId: cursor,
          decodePreviews: false,
        );
        for (final item in page.items) {
          if (!isSelectableInMediaPicker(item, now)) continue;
          final bytes = item.previewBytes;
          if (bytes != null && bytes.isNotEmpty) {
            MediaCache.instance.put(item.id, bytes);
          }
          fetched.add(item.withoutPreviewBytes());
        }
        cursor = page.nextCursor;
        hasMore = page.hasMore;
        if (fetched.isNotEmpty || !hasMore || cursor == null) break;
      }
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(fetched);
        _nextCursor = cursor;
        _hasMore = hasMore;
        _loadingInitial = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingInitial = false;
        _loadingMore = false;
        _error = formatAdminError(e, isAr: context.isAr);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 520;

    return Dialog(
      key: const Key('mediaPickerDialog'),
      insetPadding: narrow ? const EdgeInsets.all(10) : const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 780,
          maxHeight: size.height * 0.85,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.photo_library_outlined, color: context.pal.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('mediaPickerTitle'),
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.primary),
                    ),
                  ),
                  IconButton(
                    key: const Key('mediaPickerClose'),
                    tooltip: context.tr('close'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: _buildBody(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loadingInitial) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${context.tr('mediaPickerLoadError')}: $_error',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.pal.alert),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadPage(reset: true),
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('retry')),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Center(
          child: Text(
            context.tr('mediaPickerEmpty'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.pal.muted),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = (constraints.maxWidth - 24).clamp(160.0, 1200.0);
        final cols = avail < 440 ? 2 : (avail < 680 ? 3 : 4);
        final tileWidth = ((avail - (cols - 1) * 10) / cols).floorToDouble();

        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final item in _items)
                    SizedBox(
                      width: tileWidth,
                      child: _MediaPickerTile(
                        item: item,
                        loader: widget.media.load,
                        tileWidth: tileWidth,
                        atRefLimit: item.hasExplicitRefs &&
                            item.refCount >= MediaLimits.maxRefs &&
                            (widget.currentDocPath == null || !item.refs!.contains(widget.currentDocPath)),
                        onTap: () {
                          final atLimit = item.hasExplicitRefs &&
                              item.refCount >= MediaLimits.maxRefs &&
                              (widget.currentDocPath == null || !item.refs!.contains(widget.currentDocPath));
                          if (atLimit) {
                            ScaffoldMessenger.maybeOf(context)
                              ?..hideCurrentSnackBar()
                              ..showSnackBar(SnackBar(content: Text(context.tr('mediaRefLimitReached'))));
                            return;
                          }
                          Navigator.pop(context, item);
                        },
                      ),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  '${context.tr('mediaPickerLoadError')}: $_error',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.pal.alert, fontSize: 12),
                ),
              ],
              if (_hasMore) ...[
                const SizedBox(height: 14),
                Center(
                  child: OutlinedButton.icon(
                    key: const Key('mediaPickerLoadMore'),
                    onPressed: _loadingMore ? null : () => _loadPage(reset: false),
                    icon: _loadingMore
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.expand_more),
                    label: Text(context.tr('mediaPickerLoadMore')),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MediaPickerTile extends StatelessWidget {
  final MediaListItem item;
  final MediaLoader loader;
  final double tileWidth;
  final bool atRefLimit;
  final VoidCallback onTap;

  const _MediaPickerTile({
    required this.item,
    required this.loader,
    required this.tileWidth,
    required this.atRefLimit,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final thumbCache = (tileWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720);
    final kb = (item.bytes / 1000).clamp(0, 999999).toStringAsFixed(0);
    final sizeText = (item.w != null && item.h != null)
        ? context.tr('imageSize', {'w': '${item.w}', 'h': '${item.h}', 'kb': kb})
        : context.tr('mediaBytesKb', {'kb': kb});
    final usageText = atRefLimit
        ? context.tr('mediaRefLimitBadge')
        : item.hasExplicitRefs
            ? context.tr('mediaUsedIn', {'n': '${item.refCount}'})
            : context.tr('mediaLegacyUnlinked');

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('mediaPickerItem-${item.id}'),
        onTap: onTap,
        child: Opacity(
          opacity: atRefLimit ? 0.65 : 1.0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 4 / 3,
                child: Container(
                  color: context.pal.surfaceAlt,
                  child: MediaImageView(
                    image: MediaImage.inline(item.id, w: item.w, h: item.h),
                    loader: loader,
                    fit: BoxFit.cover,
                    coverCacheSize: thumbCache,
                    placeholder: Center(child: Icon(Icons.image_outlined, color: context.pal.muted)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      sizeText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.ink),
                    ),
                    if (item.createdAt != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        fmtDate(item.createdAt!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: context.pal.muted),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: atRefLimit ? context.pal.alert.withValues(alpha: 0.12) : context.pal.surfaceAlt,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        usageText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: atRefLimit ? context.pal.alert : context.pal.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
