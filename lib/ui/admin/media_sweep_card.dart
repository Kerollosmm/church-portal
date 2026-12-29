import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/media_repository.dart';
import '../../domain/media.dart';
import '../../domain/media_audit.dart';
import '../../domain/revisions.dart';
import '../widgets/item_image.dart';
import 'admin_action_guard.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';

/// Owner-only «تنظيف الصور غير المستخدمة» card inside [AdvancedOwnerScreen]
/// (#165): scans all 11 [allMediaContentCollections] (including `donations`
/// and 30-day trash), `admin_revisions`, and `media/` in pages of 20, protects
/// uploads younger than 15 minutes, batch-deletes confirmed orphans, and offers
/// `refs` backfill for legacy media docs.
class MediaSweepCard extends StatefulWidget {
  final AdminBackend repo;
  final DateTime Function()? clock;

  const MediaSweepCard({
    super.key,
    required this.repo,
    this.clock,
  });

  @override
  State<MediaSweepCard> createState() => _MediaSweepCardState();
}

class _MediaSweepCardState extends State<MediaSweepCard> {
  final AdminActionGuard _actionGuard = AdminActionGuard();
  bool _scanning = false;
  bool _deleting = false;
  bool _backfilling = false;
  int _progressDone = 0;
  int _progressTotal = 0;
  MediaAuditResult? _result;
  List<MediaListItem>? _auditedMediaItems;
  String? _error;

  bool get _busy => _scanning || _deleting || _backfilling;
  bool get _controlsDisabled => _actionGuard.isAnyBusy || _busy;

  void _onActionGuardChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onActionGuardChanged);
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onActionGuardChanged);
    _actionGuard.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MediaSweepCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _result = null;
      _auditedMediaItems = null;
      _error = null;
    }
  }

  String _formatSize(int bytes, {required bool isAr}) {
    if (bytes >= 1000000) {
      final mb = (bytes / 1000000).toStringAsFixed(2);
      return isAr ? '$mb م.ب' : '$mb MB';
    }
    final kb = bytes == 0 ? 0 : (bytes / 1000).ceil();
    return isAr ? '$kb ك.ب' : '$kb KB';
  }

  Future<({List<({String collection, String docId, Map<String, dynamic> data})> allDocs, List<Map<String, dynamic>> allRevisions})>
      _scanLiveDocsAndRevisions() async {
    final colSnapshots = await Future.wait([
      for (final col in allMediaContentCollections) widget.repo.getCollectionOnce(col),
    ]);
    // Read revisions strictly after content collections so a concurrent save
    // that atomically moves a media reference from a content document into its
    // revision is observed in at least one of the two reads.
    final revDocs = await widget.repo.getCollectionOnce(adminRevisionsCollection);

    final allDocs = <({String collection, String docId, Map<String, dynamic> data})>[];
    for (var i = 0; i < allMediaContentCollections.length; i++) {
      final col = allMediaContentCollections[i];
      for (final d in colSnapshots[i]) {
        allDocs.add((collection: col, docId: d.id, data: d.data));
      }
    }
    return (
      allDocs: allDocs,
      allRevisions: [for (final r in revDocs) r.data],
    );
  }

  Future<List<MediaListItem>> _loadMediaMetadata(MediaRepository media) async {
    final mediaItems = <MediaListItem>[];
    String? cursor;
    while (true) {
      final page = await media.listPage(
        limit: 20,
        startAfterId: cursor,
        decodePreviews: false,
      );
      for (final item in page.items) {
        mediaItems.add(item.withoutPreviewBytes());
      }
      if (!page.hasMore || page.nextCursor == null || page.nextCursor == cursor) break;
      cursor = page.nextCursor;
    }
    return mediaItems;
  }

  Future<MediaAuditResult> _auditWithLiveDocs(List<MediaListItem> mediaItems) async {
    final live = await _scanLiveDocsAndRevisions();
    final now = (widget.clock?.call() ?? DateTime.now()).toUtc();
    return auditMediaLibrary(
      mediaItems: mediaItems,
      allDocs: live.allDocs,
      allRevisions: live.allRevisions,
      now: now,
    );
  }

  Future<MediaAuditResult> _loadAndAudit(MediaRepository media) async {
    late ({
      List<({String collection, String docId, Map<String, dynamic> data})> allDocs,
      List<Map<String, dynamic>> allRevisions,
    }) live;
    late List<MediaListItem> mediaItems;
    await Future.wait([
      _scanLiveDocsAndRevisions().then((v) => live = v),
      _loadMediaMetadata(media).then((v) => mediaItems = v),
    ]);
    _auditedMediaItems = mediaItems;
    final now = (widget.clock?.call() ?? DateTime.now()).toUtc();
    return auditMediaLibrary(
      mediaItems: mediaItems,
      allDocs: live.allDocs,
      allRevisions: live.allRevisions,
      now: now,
    );
  }

  Future<void> _scan() => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final media = repo.media;
        if (media == null || _busy) return;
        setState(() {
          _scanning = true;
          _error = null;
        });
        try {
          final result = await _loadAndAudit(media);
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(() {
            _result = result;
            _scanning = false;
          });
        } catch (e) {
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(() {
            _result = null;
            _auditedMediaItems = null;
            _scanning = false;
            _error = context.tr('adv_sweepScanFailed', {'e': formatAdminError(e, isAr: context.isAr)});
          });
        } finally {
          if (mounted && _scanning) setState(() => _scanning = false);
        }
      });

  Future<void> _deleteOrphans() => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final media = repo.media;
        final scan = _result;
        if (media == null || scan == null || scan.orphanItems.isEmpty || _busy) return;

        final isAr = context.isAr;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final orphans = List<MediaListItem>.of(scan.orphanItems);
        final ok = await confirmNamedAction(
          context,
          title: context.tr('adv_sweepDeleteConfirmTitle'),
          summary: context.tr('adv_sweepDeleteConfirmBody', {
            'n': '${orphans.length}',
            'size': _formatSize(scan.reclaimableBytes, isAr: isAr),
          }),
          actionLabel: context.tr('adv_sweepDeleteAction'),
          destructive: true,
        );
        if (!ok || !mounted || !identical(widget.repo, repo)) return;

        setState(() {
          _deleting = true;
          _progressDone = 0;
          _progressTotal = orphans.length;
          _error = null;
        });

        final deletedIds = <String>{};
        var skippedReferenced = 0;
        try {
          // Re-audit live docs & revisions once right before deleting (reusing the
          // audited media metadata list) so scan-time orphans that gained a
          // reference after the scan are skipped safely without re-scanning per item.
          final mediaItems = _auditedMediaItems ?? await _loadMediaMetadata(media);
          if (!mounted || !identical(widget.repo, repo)) return;
          _auditedMediaItems = mediaItems;
          final freshAudit = await _auditWithLiveDocs(mediaItems);
          if (!mounted || !identical(widget.repo, repo)) return;
          final freshOrphanIds = {for (final o in freshAudit.orphanItems) o.id};
          final stillDeletable = <MediaListItem>[
            for (final item in orphans)
              if (freshOrphanIds.contains(item.id)) item,
          ];
          skippedReferenced += orphans.length - stillDeletable.length;
          setState(() => _progressTotal = stillDeletable.length);

          final freshCommittedRefs = <String, List<String>>{
            ...freshAudit.refsMap,
            for (final id in freshAudit.overflowedIds) id: const ['overflow'],
          };

          for (var i = 0; i < stillDeletable.length; i += 20) {
            final end = (i + 20) > stillDeletable.length ? stillDeletable.length : i + 20;
            final chunk = stillDeletable.sublist(i, end);
            final chunkIds = [for (final item in chunk) item.id];
            final res = media is FirestoreMediaRepository
                ? await media.deleteUnreferencedBatch(
                    chunkIds,
                    committedRefsSnapshot: freshCommittedRefs,
                    committedRefsComplete: true,
                  )
                : await media.deleteUnreferencedBatch(
                    chunkIds,
                    committedRefsSnapshot: freshCommittedRefs,
                  );
            deletedIds.addAll(res.deleted);
            skippedReferenced += res.skippedReferenced.length;
            for (final id in res.deleted) {
              MediaCache.instance.evict(id);
            }
            if (!mounted || !identical(widget.repo, repo)) return;
            setState(() => _progressDone = deletedIds.length);
          }
          if (deletedIds.isNotEmpty) {
            _auditedMediaItems = [
              for (final item in mediaItems)
                if (!deletedIds.contains(item.id)) item,
            ];
          }
          if (!mounted || !identical(widget.repo, repo)) return;
          final doneMsg = skippedReferenced > 0
              ? '${context.tr('adv_sweepDeletedDone', {'n': '${deletedIds.length}'})} • ${context.tr('adv_sweepDeleteSkipped', {'n': '$skippedReferenced'})}'
              : context.tr('adv_sweepDeletedDone', {'n': '${deletedIds.length}'});
          setState(() {
            _result = freshAudit.withoutDeletedIds(deletedIds);
            _deleting = false;
          });
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(doneMsg)));
        } catch (e) {
          if (deletedIds.isNotEmpty && _auditedMediaItems != null) {
            _auditedMediaItems = [
              for (final item in _auditedMediaItems!)
                if (!deletedIds.contains(item.id)) item,
            ];
          }
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(() {
            _result = _result?.withoutDeletedIds(deletedIds);
            _deleting = false;
            _error = context.tr('adv_sweepDeleteFailed', {'e': formatAdminError(e, isAr: context.isAr)});
          });
        } finally {
          if (mounted && _deleting) setState(() => _deleting = false);
        }
      });

  Future<void> _backfillRefs() => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final media = repo.media;
        final scan = _result;
        if (media == null || scan == null || scan.backfillTargets.isEmpty || _busy) return;

        final messenger = ScaffoldMessenger.maybeOf(context);
        setState(() {
          _backfilling = true;
          _progressDone = 0;
          _progressTotal = scan.backfillTargets.length;
          _error = null;
        });

        var updated = 0;
        try {
          // Re-audit live docs & revisions right before writing (reusing the
          // audited media metadata list) so a photo reused after the initial scan
          // is never overwritten with stale refs.
          final mediaItems = _auditedMediaItems ?? await _loadMediaMetadata(media);
          if (!mounted || !identical(widget.repo, repo)) return;
          _auditedMediaItems = mediaItems;
          final freshAudit = await _auditWithLiveDocs(mediaItems);
          final entries = freshAudit.backfillTargets.entries.toList();
          if (!mounted || !identical(widget.repo, repo)) return;
          if (entries.isEmpty) {
            final emptyMsg = context.tr('adv_sweepBackfillEmpty');
            setState(() {
              _result = freshAudit;
              _backfilling = false;
            });
            messenger
              ?..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(emptyMsg)));
            return;
          }
          setState(() => _progressTotal = entries.length);

          final writtenRefs = <String, List<String>>{};
          for (var i = 0; i < entries.length; i += 20) {
            final end = (i + 20) > entries.length ? entries.length : i + 20;
            final chunk = entries.sublist(i, end);
            await Future.wait([
              for (final e in chunk)
                media.setRefs(e.key, e.value).then((_) {
                  writtenRefs[e.key] = List<String>.from(e.value);
                  updated++;
                }),
            ]);
            if (!mounted || !identical(widget.repo, repo)) return;
            setState(() => _progressDone = updated);
          }
          if (writtenRefs.isNotEmpty) {
            _auditedMediaItems = [
              for (final item in mediaItems)
                if (writtenRefs.containsKey(item.id))
                  MediaListItem(
                    id: item.id,
                    w: item.w,
                    h: item.h,
                    bytes: item.bytes,
                    createdAt: item.createdAt,
                    createdBy: item.createdBy,
                    refs: writtenRefs[item.id],
                  )
                else
                  item,
            ];
          }
          if (!mounted || !identical(widget.repo, repo)) return;
          final doneMsg = context.tr('adv_sweepBackfillDone', {'n': '$updated'});
          setState(() {
            _result = MediaAuditResult(
              totalCount: freshAudit.totalCount,
              referencedCount: freshAudit.referencedCount,
              orphanItems: freshAudit.orphanItems,
              recentSkippedCount: freshAudit.recentSkippedCount,
              reclaimableBytes: freshAudit.reclaimableBytes,
              refsMap: freshAudit.refsMap,
              backfillTargets: const {},
              overflowedIds: freshAudit.overflowedIds,
            );
            _backfilling = false;
          });
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(doneMsg)));
        } catch (e) {
          if (!mounted || !identical(widget.repo, repo)) return;
          setState(() {
            _backfilling = false;
            _error = context.tr('adv_sweepBackfillFailed', {'e': formatAdminError(e, isAr: context.isAr)});
          });
        } finally {
          if (mounted && _backfilling) setState(() => _backfilling = false);
        }
      });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final media = widget.repo.media;
    final scan = _result;
    final isAr = context.isAr;

    return Card(
      key: const ValueKey('adv-media-sweep'),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.cleaning_services_outlined, color: context.pal.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('adv_sweepTitle'),
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              context.tr('adv_sweepHint'),
              style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('adv-media-scan'),
                  onPressed: media == null || _controlsDisabled ? null : _scan,
                  icon: _scanning
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.search_rounded),
                  label: Text(context.tr(_scanning ? 'adv_sweepScanning' : 'adv_sweepScan')),
                ),
                FilledButton.icon(
                  key: const ValueKey('adv-media-delete'),
                  style: FilledButton.styleFrom(
                    backgroundColor: context.pal.alert,
                    foregroundColor: context.pal.onAlert,
                  ),
                  onPressed: media == null || _controlsDisabled || scan == null || scan.orphanItems.isEmpty
                      ? null
                      : _deleteOrphans,
                  icon: _deleting
                      ? SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.pal.disabledSpinnerFor(context.pal.alert),
                          ),
                        )
                      : const Icon(Icons.delete_sweep_outlined),
                  label: Text(
                    _deleting
                        ? context.tr('adv_sweepDeleteProgress', {
                            'done': '$_progressDone',
                            'total': '$_progressTotal',
                          })
                        : context.tr('adv_sweepDelete'),
                  ),
                ),
                if (scan != null && scan.backfillTargets.isNotEmpty)
                  OutlinedButton.icon(
                    key: const ValueKey('adv-media-backfill'),
                    onPressed: media == null || _controlsDisabled ? null : _backfillRefs,
                    icon: _backfilling
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.link_outlined),
                    label: Text(
                      _backfilling
                          ? context.tr('adv_sweepBackfillProgress', {
                              'done': '$_progressDone',
                              'total': '$_progressTotal',
                            })
                          : context.tr('adv_sweepBackfill'),
                    ),
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
            ],
            if (scan != null) ...[
              const Divider(height: 22),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _SweepStatChip(context.tr('adv_sweepTotal', {'n': '${scan.totalCount}'})),
                  _SweepStatChip(context.tr('adv_sweepReferenced', {'n': '${scan.referencedCount}'})),
                  _SweepStatChip(
                    scan.orphanItems.isEmpty
                        ? context.tr('adv_sweepNone')
                        : context.tr('adv_sweepOrphans', {
                            'n': '${scan.orphanItems.length}',
                            'size': _formatSize(scan.reclaimableBytes, isAr: isAr),
                          }),
                    alert: scan.orphanItems.isNotEmpty,
                  ),
                ],
              ),
              if (scan.recentSkippedCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  context.tr('adv_sweepRecentSkipped', {'n': '${scan.recentSkippedCount}'}),
                  style: TextStyle(fontSize: 12, color: context.pal.muted),
                ),
              ],
              if (scan.orphanItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final avail = constraints.maxWidth.clamp(140.0, 900.0);
                    final cols = avail < 340 ? 2 : (avail < 560 ? 3 : 4);
                    final tileW = ((avail - (cols - 1) * 8) / cols).floorToDouble();
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in scan.orphanItems)
                          SizedBox(
                            key: ValueKey('adv-orphan-${item.id}'),
                            width: tileW,
                            child: Container(
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: context.pal.surfaceAlt,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: context.pal.alert.withValues(alpha: 0.35)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AspectRatio(
                                    aspectRatio: 4 / 3,
                                    child: media == null
                                        ? const SizedBox.shrink()
                                        : MediaImageView(
                                            image: MediaImage.inline(item.id, w: item.w, h: item.h),
                                            loader: media.load,
                                            fit: BoxFit.cover,
                                            placeholder: Center(
                                              child: Icon(Icons.image_outlined, color: context.pal.muted),
                                            ),
                                          ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Text(
                                      _formatSize(item.bytes, isAr: isAr),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12, color: context.pal.ink, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SweepStatChip extends StatelessWidget {
  final String text;
  final bool alert;
  const _SweepStatChip(this.text, {this.alert = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: alert ? context.pal.alert.withValues(alpha: 0.12) : context.pal.surfaceAlt,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: alert ? context.pal.pillForeground(context.pal.alert, alpha: 0.12) : context.pal.ink,
          ),
        ),
      );
}
