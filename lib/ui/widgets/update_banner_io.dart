import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/app_update.dart';
import '../../state/providers.dart';

/// Visual kind for a cleaned release-notes line in [UpdateSheet].
enum UpdateNoteKind { heading, bullet, paragraph }

/// A single cleaned line of release notes ready for UI rendering.
class UpdateNoteLine {
  final UpdateNoteKind kind;
  final String text;
  const UpdateNoteLine(this.kind, this.text);
}

final _markdownHeadingRe = RegExp(r'^\s*#{1,6}\s*(.+?)\s*#*\s*$');
final _markdownBulletRe = RegExp(r'^\s*[-*•+]\s+(.+)$');
final _inlineMarkdownRe = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`');
final _redundantNotesTitleRe = RegExp(
  r'^(?:'
  r'ملاحظات الإصدار(?:\s*\(\s*release\s+notes\s*\))?'
  r'|release\s+notes(?:\s*\(\s*ملاحظات الإصدار\s*\))?'
  r"|what'?s\s+new(?:\s+in\s+this\s+release)?"
  r'|ما الجديد(?:\s+في\s+هذا\s+الإصدار)?'
  r')[\s:：-]*$',
  caseSensitive: false,
);

String _cleanInlineMarkdown(String text) => text.replaceAllMapped(
      _inlineMarkdownRe,
      (m) => m.group(1) ?? m.group(2) ?? m.group(3) ?? '',
    ).trim();

UpdateNoteLine? _noteLineOrNull(
  UpdateNoteKind kind,
  String raw, {
  bool skipRedundant = false,
}) {
  final cleaned = _cleanInlineMarkdown(raw);
  if (cleaned.isEmpty) return null;
  if (skipRedundant && _redundantNotesTitleRe.hasMatch(cleaned)) return null;
  return UpdateNoteLine(kind, cleaned);
}

UpdateNoteLine? _parseReleaseNoteLine(String rawLine) {
  final trimmed = rawLine.trim();
  if (trimmed.isEmpty || _redundantNotesTitleRe.hasMatch(trimmed)) return null;

  final headingMatch = _markdownHeadingRe.firstMatch(trimmed);
  if (headingMatch != null) {
    return _noteLineOrNull(
      UpdateNoteKind.heading,
      headingMatch.group(1) ?? '',
      skipRedundant: true,
    );
  }

  final bulletMatch = _markdownBulletRe.firstMatch(trimmed);
  if (bulletMatch != null) {
    return _noteLineOrNull(UpdateNoteKind.bullet, bulletMatch.group(1) ?? '');
  }

  return _noteLineOrNull(UpdateNoteKind.paragraph, trimmed);
}

/// Strips redundant release-notes markdown headings (such as
/// `# ملاحظات الإصدار (Release Notes)`) and leading markdown heading/bullet
/// markers so [UpdateSheet] renders release notes cleanly in Arabic and English.
@visibleForTesting
List<UpdateNoteLine> parseUpdateReleaseNotes(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').trim();
  if (normalized.isEmpty) return const [];
  return normalized
      .split('\n')
      .map(_parseReleaseNoteLine)
      .whereType<UpdateNoteLine>()
      .toList();
}

/// In-app update notification banner shown at top of the app (ADR-058 / PR B §3.3).
class UpdateBanner extends ConsumerStatefulWidget {
  final UpdateDecision? decision;
  final bool autoStartDownload;
  final bool hideBanner;
  final double startInset;
  final double topInset;

  const UpdateBanner({
    super.key,
    this.decision,
    this.autoStartDownload = true,
    this.hideBanner = false,
    this.startInset = 0.0,
    this.topInset = 0.0,
  });

  /// Displays the modal bottom sheet for in-app update installation.
  static Future<void> showUpdateSheet(
    BuildContext context,
    UpdateDecision decision, {
    bool autoStartDownload = true,
  }) => _UpdateBannerState.showUpdateSheet(context, decision, autoStartDownload: autoStartDownload);

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

const Map<String, List<String>> _updateStrings = {
  'updateAvailable': ['يتوفر تحديث جديد للتطبيق (إصدار {version})', 'A new app update is available (v{version})'],
  'updateNow': ['تحديث الآن', 'Update now'],
  'updateDismiss': ['إغلاق', 'Dismiss'],
  'updateSheetTitle': ['تحديث التطبيق', 'App update'],
  'updateWhatsNew': ['ما الجديد في هذا الإصدار:', "What's new in this release:"],
  'updateDownloading': ['جارٍ تحميل التحديث...', 'Downloading update...'],
  'updateCancel': ['إلغاء', 'Cancel'],
  'updateInstall': ['تثبيت الآن', 'Install now'],
  'updateInstalling': ['جارٍ فتح مُثبّت التحديث...', 'Opening update installer...'],
  'updateInstallingHint': ['اتبع تعليمات النظام لإكمال التثبيت.', 'Follow the system prompt to finish installing.'],
  'updateReadyToInstall': ['اكتمل التحميل وجاهز للتثبيت', 'Download complete, ready to install'],
  'updatePermissionRequired': ['يلزم السماح بتثبيت التطبيقات من هذا المصدر', 'Permission required to install apps from this source'],
  'updatePermissionGuide': ['اضغط هنا لفتح الإعدادات والسماح بتثبيت التحديث، ثم عد إلى التطبيق.', 'Tap here to open Settings and allow installing the update, then return to the app.'],
  'updateOpenSettings': ['فتح الإعدادات', 'Open Settings'],
  'updateIntegrityError': ['الملف تالف أو غير مكتمل — أعد المحاولة', 'The file is corrupt or incomplete. Please try again.'],
  'updateSignatureError': ['هذا الإصدار لا يمكن تثبيته فوق النسخة الحالية — احذف التطبيق ثم ثبّته من الموقع', 'This version cannot be installed over the current app. Uninstall and reinstall from the website.'],
  'updateFailed': ['تعذّر التحديث الآن — أعد المحاولة لاحقًا', 'Could not update at this time. Please try again later.'],
  'updateRetry': ['إعادة المحاولة', 'Retry'],
};

class _UpdateBannerState extends ConsumerState<UpdateBanner> {
  @override
  void initState() {
    super.initState();
    registerStrings(_updateStrings);
  }

  /// The build the user dismissed in this session; a newer announced build shows again.
  int? _dismissedBuild;

  /// The forced target build for which [UpdateSheet] is currently scheduled or open.
  int? _activeForcedSheetBuild;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb && widget.decision == null) {
      return const SizedBox.shrink();
    }

    final decision = widget.decision ?? ref.watch(updateDecisionProvider).value;
    if (decision == null || !decision.hasUpdate) {
      return const SizedBox.shrink();
    }

    if (decision.isForced) {
      _scheduleForcedSheet(decision);
    }

    if (widget.hideBanner) {
      return const SizedBox.shrink();
    }

    if (_dismissedBuild != null && _dismissedBuild == decision.targetBuild && !decision.isForced) {
      return const SizedBox.shrink();
    }

    final pal = context.pal;
    final startPadding = widget.startInset > 0 ? widget.startInset : 14.0;
    final topPadding = 10.0 + widget.topInset;

    return Semantics(
      container: true,
      label: context.tr('updateAvailable', {'version': decision.targetVersion}),
      child: Container(
        key: const Key('appUpdateBanner'),
        width: double.infinity,
        decoration: BoxDecoration(
          color: pal.notice,
          border: Border(
            bottom: BorderSide(color: pal.noticeEdge, width: 1.0),
          ),
        ),
        padding: EdgeInsetsDirectional.fromSTEB(startPadding, topPadding, 14, 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final isNarrow = constraints.maxWidth < 420 || textScale >= 1.4;

            final contentText = Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: pal.noticeInk.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.system_update_rounded, size: 18, color: pal.noticeInk),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('updateAvailable', {'version': decision.targetVersion}),
                    key: const Key('updateBannerText'),
                    style: TextStyle(
                      color: pal.noticeInk,
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      height: 1.3,
                    ),
                    maxLines: isNarrow ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );

            final actions = Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonal(
                  key: const Key('updateNowButton'),
                  onPressed: () => _handleUpdateNowPressed(context, decision),
                  style: FilledButton.styleFrom(
                    backgroundColor: pal.primary,
                    foregroundColor: readableOn(pal.onPrimary, [pal.primary]),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    minimumSize: const Size(0, 36),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                  child: Text(
                    context.tr('updateNow'),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                  ),
                ),
                if (!decision.isForced)
                  IconButton(
                    key: const Key('dismissUpdateButton'),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: pal.noticeInk,
                    tooltip: context.tr('updateDismiss'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _dismiss(decision),
                  ),
              ],
            );

            if (isNarrow) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  contentText,
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: actions,
                  ),
                ],
              );
            }

            return Row(
              children: [
                Expanded(child: contentText),
                const SizedBox(width: 12),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }

  void _dismiss(UpdateDecision decision) async {
    setState(() => _dismissedBuild = decision.targetBuild);
    final updater = ref.read(appUpdaterProvider);
    await updater.dismissUpdate(decision.targetBuild);
    ref.invalidate(updateDecisionProvider);
  }

  /// Displays the modal bottom sheet for in-app update installation.
  /// When [decision.isForced] is true, the sheet cannot be dismissed by tapping outside or dragging down.
  static Future<void> showUpdateSheet(
    BuildContext context,
    UpdateDecision decision, {
    bool autoStartDownload = true,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: !decision.isForced,
      enableDrag: !decision.isForced,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => UpdateSheet(
        decision: decision,
        autoStart: autoStartDownload,
      ),
    );
  }

  void _scheduleForcedSheet(UpdateDecision decision) {
    if (_activeForcedSheetBuild == decision.targetBuild) return;
    _activeForcedSheetBuild = decision.targetBuild;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        if (_activeForcedSheetBuild == decision.targetBuild) {
          _activeForcedSheetBuild = null;
        }
        return;
      }
      _openUpdateSheet(context, decision).whenComplete(() {
        if (_activeForcedSheetBuild == decision.targetBuild) {
          _activeForcedSheetBuild = null;
        }
      });
    });
  }

  void _handleUpdateNowPressed(BuildContext context, UpdateDecision decision) {
    if (decision.isForced) {
      if (_activeForcedSheetBuild == decision.targetBuild) return;
      _activeForcedSheetBuild = decision.targetBuild;
      _openUpdateSheet(context, decision).whenComplete(() {
        if (_activeForcedSheetBuild == decision.targetBuild) {
          _activeForcedSheetBuild = null;
        }
      });
      return;
    }
    _openUpdateSheet(context, decision);
  }

  Future<void> _openUpdateSheet(BuildContext context, UpdateDecision decision) {
    return showUpdateSheet(
      context,
      decision,
      autoStartDownload: widget.autoStartDownload,
    );
  }
}

enum _UpdateStatus {
  idle,
  downloading,
  permissionNeeded,
  installing,
  readyToInstall,
  error,
}

/// Modal bottom sheet guiding the in-app update download and installation.
class UpdateSheet extends ConsumerStatefulWidget {
  final UpdateDecision decision;
  final bool autoStart;

  const UpdateSheet({
    super.key,
    required this.decision,
    this.autoStart = true,
  });

  @override
  ConsumerState<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends ConsumerState<UpdateSheet> with WidgetsBindingObserver {
  _UpdateStatus _status = _UpdateStatus.idle;
  UpdateDownloadProgress? _progress;
  LocalizedMessage? _errorMessage;
  String? _downloadedFilePath;
  StreamSubscription<UpdateDownloadProgress>? _downloadSub;
  bool _checkingPermissionOnResume = false;

  @override
  void initState() {
    super.initState();
    registerStrings(_updateStrings);
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoStart && widget.decision.asset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startDownload();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _downloadSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_status == _UpdateStatus.installing) {
      setState(() {
        _status = _UpdateStatus.readyToInstall;
      });
    } else if (_status == _UpdateStatus.permissionNeeded) {
      _recheckPermissionOnResume();
    }
  }

  Future<void> _recheckPermissionOnResume() async {
    if (_checkingPermissionOnResume) return;
    _checkingPermissionOnResume = true;
    try {
      final updater = ref.read(appUpdaterProvider);
      final canInstall = await updater.canRequestPackageInstalls();
      if (!mounted || _status != _UpdateStatus.permissionNeeded || !canInstall) return;
      final path = _downloadedFilePath;
      if (path != null) {
        _install(path);
      } else {
        setState(() => _status = _UpdateStatus.idle);
      }
    } finally {
      _checkingPermissionOnResume = false;
    }
  }

  void _startDownload() {
    final asset = widget.decision.asset;
    if (asset == null) {
      setState(() {
        _status = _UpdateStatus.error;
        _errorMessage = const LocalizedMessage('updateFailed');
      });
      return;
    }

    setState(() {
      _status = _UpdateStatus.downloading;
      _errorMessage = null;
    });

    final updater = ref.read(appUpdaterProvider);
    _downloadSub?.cancel();
    _downloadSub = updater.downloadUpdate(asset, build: widget.decision.targetBuild).listen(
      (progress) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
        });
        if (progress.isDone && progress.filePath != null) {
          _onDownloadComplete(progress.filePath!);
        }
      },
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _status = _UpdateStatus.error;
          if (err is UpdateIntegrityException) {
            _errorMessage = const LocalizedMessage('updateIntegrityError');
          } else {
            _errorMessage = const LocalizedMessage('updateFailed');
          }
        });
      },
    );
  }

  void _cancelDownload() {
    _downloadSub?.cancel();
    setState(() {
      _status = _UpdateStatus.idle;
      _progress = null;
    });
  }

  void _onDownloadComplete(String filePath) async {
    _downloadedFilePath = filePath;
    final updater = ref.read(appUpdaterProvider);

    final canInstall = await updater.canRequestPackageInstalls();
    if (!canInstall) {
      if (!mounted) return;
      setState(() {
        _status = _UpdateStatus.permissionNeeded;
      });
      return;
    }

    // The user may have closed a non-forced sheet while the permission check ran.
    if (!mounted) return;
    _install(filePath);
  }

  void _install(String filePath) async {
    setState(() {
      _status = _UpdateStatus.installing;
      _errorMessage = null;
    });

    final updater = ref.read(appUpdaterProvider);
    try {
      await updater.installDownloadedUpdate(
        filePath,
        expectedCertSha256:
            widget.decision.certSha256.isNotEmpty ? widget.decision.certSha256 : null,
      );
    } on UpdateSignatureException {
      if (!mounted) return;
      setState(() {
        _status = _UpdateStatus.error;
        _errorMessage = const LocalizedMessage('updateSignatureError');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _UpdateStatus.error;
        _errorMessage = const LocalizedMessage('updateFailed');
      });
    }
  }

  void _requestPermission() async {
    final updater = ref.read(appUpdaterProvider);
    await updater.openManageUnknownApps();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final rawNotes = context.pick(widget.decision.notesAr, widget.decision.notesEn);
    final noteLines = parseUpdateReleaseNotes(rawNotes);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.90;

    return PopScope(
      canPop: !widget.decision.isForced,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 520, maxHeight: maxSheetHeight),
            child: Container(
              margin: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottomInset),
              decoration: BoxDecoration(
                color: pal.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: pal.hairline, width: 1.0),
                boxShadow: pal.panelShadow,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: pal.hairline,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Header row
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: pal.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.system_update_rounded, color: pal.primary, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.tr('updateSheetTitle'),
                                style: TextStyle(
                                  color: pal.ink,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 18,
                                ),
                              ),
                              Text(
                                context.tr('versionLabel', {'v': widget.decision.targetVersion}),
                                style: TextStyle(
                                  color: pal.muted,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!widget.decision.isForced)
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            color: pal.muted,
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Divider(color: pal.hairline, height: 1),
                    const SizedBox(height: 14),

                    // Release notes section
                    if (noteLines.isNotEmpty) ...[
                      Text(
                        context.tr('updateWhatsNew'),
                        style: TextStyle(
                          color: pal.ink,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildReleaseNotesCard(pal, noteLines),
                      const SizedBox(height: 16),
                    ],

                    // Dynamic state widgets
                    _buildStateContent(context, pal),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReleaseNotesCard(OccasionColors pal, List<UpdateNoteLine> lines) {
    return Container(
      key: const Key('updateReleaseNotesCard'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.hairline, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) SizedBox(height: lines[i].kind == UpdateNoteKind.heading ? 10 : 6),
            _buildNoteLine(pal, lines[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildNoteLine(OccasionColors pal, UpdateNoteLine line) {
    if (line.kind == UpdateNoteKind.heading) {
      return Text(
        line.text,
        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700, fontSize: 13.5, height: 1.35),
      );
    }
    if (line.kind == UpdateNoteKind.bullet) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(color: pal.primary, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(line.text, style: TextStyle(color: pal.ink, fontSize: 13, height: 1.45)),
          ),
        ],
      );
    }
    return Text(line.text, style: TextStyle(color: pal.ink, fontSize: 13, height: 1.45));
  }

  Widget _buildStatusCard(OccasionColors pal, {required Widget child, Key? key}) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.hairline, width: 1.0),
      ),
      child: child,
    );
  }

  Widget _buildStateContent(BuildContext context, dynamic pal) {
    switch (_status) {
      case _UpdateStatus.idle:
        return Column(
          children: [
            FilledButton.icon(
              key: const Key('startDownloadButton'),
              onPressed: _startDownload,
              icon: const Icon(Icons.download_rounded, size: 20),
              label: Text(context.tr('updateNow')),
              style: FilledButton.styleFrom(
                backgroundColor: pal.primary,
                foregroundColor: readableOn(pal.onPrimary, [pal.primary]),
                minimumSize: const Size(double.infinity, 48),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        );

      case _UpdateStatus.downloading:
        return _buildDownloadingState(context, pal as OccasionColors);

      case _UpdateStatus.permissionNeeded:
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: pal.alertGround,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: pal.alert.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.security_rounded, color: pal.alert, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('updatePermissionRequired'),
                      style: TextStyle(color: pal.alert, fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                context.tr('updatePermissionGuide'),
                style: TextStyle(color: pal.ink, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
                  final isNarrow = constraints.maxWidth < 280 || textScale >= 1.5;
                  final settingsBtn = FilledButton.tonal(
                    key: const Key('openSettingsButton'),
                    onPressed: _requestPermission,
                    child: Text(context.tr('updateOpenSettings')),
                  );
                  final installBtn = FilledButton(
                    key: const Key('retryInstallButton'),
                    onPressed: () {
                      if (_downloadedFilePath != null) {
                        _onDownloadComplete(_downloadedFilePath!);
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: pal.primary,
                      foregroundColor: readableOn(pal.onPrimary, [pal.primary]),
                    ),
                    child: Text(context.tr('updateInstall')),
                  );

                  if (isNarrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        settingsBtn,
                        const SizedBox(height: 8),
                        installBtn,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: settingsBtn),
                      const SizedBox(width: 8),
                      installBtn,
                    ],
                  );
                },
              ),
            ],
          ),
        );

      case _UpdateStatus.installing:
        return _buildInstallingState(context, pal as OccasionColors);

      case _UpdateStatus.readyToInstall:
        return _buildReadyToInstallState(context, pal as OccasionColors);

      case _UpdateStatus.error:
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: pal.alertGround,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: pal.alert.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: pal.alert, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      (_errorMessage ?? const LocalizedMessage('updateFailed')).resolve(context),
                      style: TextStyle(color: pal.alert, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.tonal(
                  key: const Key('retryButton'),
                  onPressed: _startDownload,
                  child: Text(context.tr('updateRetry')),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildDownloadingState(BuildContext context, OccasionColors pal) {
    final currentMb = (_progress?.downloadedBytes ?? 0) / (1024 * 1024);
    final totalMb = (_progress?.totalBytes ?? widget.decision.asset?.size ?? 1) / (1024 * 1024);
    final pct = ((_progress?.percent ?? 0.0) * 100).clamp(0, 100).toStringAsFixed(0);
    final onPrimary = readableOn(pal.onPrimary, [pal.primary]);

    return _buildStatusCard(
      pal,
      key: const Key('updateDownloadingCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: pal.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.downloading_rounded, color: pal.primary, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('updateDownloading'),
                  style: TextStyle(color: pal.ink, fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: const Key('updateDownloadPercentBadge'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: pal.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$pct%',
                  style: TextStyle(
                    color: onPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            key: const Key('updateDownloadProgress'),
            value: _progress?.percent,
            backgroundColor: pal.hairline.withValues(alpha: 0.7),
            color: pal.primary,
            minHeight: 10,
            borderRadius: BorderRadius.circular(999),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
              final isNarrow = constraints.maxWidth < 280 || textScale >= 1.5;
              final downloadedLabel = context.tr('sizeMb', {'mb': currentMb.toStringAsFixed(1)});
              final totalLabel = context.tr('sizeMb', {'mb': totalMb.toStringAsFixed(1)});
              final textWidget = Text(
                '$downloadedLabel / $totalLabel ($pct%)',
                style: TextStyle(
                  color: pal.muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              );
              final cancelBtn = TextButton.icon(
                key: const Key('cancelDownloadButton'),
                onPressed: _cancelDownload,
                icon: const Icon(Icons.close_rounded, size: 16),
                label: Text(context.tr('updateCancel')),
                style: TextButton.styleFrom(
                  foregroundColor: pal.alert,
                  visualDensity: VisualDensity.compact,
                ),
              );
              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    textWidget,
                    Align(alignment: AlignmentDirectional.centerEnd, child: cancelBtn),
                  ],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Flexible(child: textWidget), cancelBtn],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInstallingState(BuildContext context, OccasionColors pal) {
    return _buildStatusCard(
      pal,
      key: const Key('updateInstallingCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: pal.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: CircularProgressIndicator(strokeWidth: 2.5, color: pal.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('updateInstalling'),
                      style: TextStyle(color: pal.ink, fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      context.tr('updateInstallingHint'),
                      style: TextStyle(color: pal.muted, fontSize: 12.5, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            backgroundColor: pal.hairline.withValues(alpha: 0.7),
            color: pal.primary,
            minHeight: 4,
            borderRadius: BorderRadius.circular(999),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyToInstallState(BuildContext context, OccasionColors pal) {
    return _buildStatusCard(
      pal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: pal.success.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.check_circle_rounded, color: pal.success, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('updateReadyToInstall'),
                  style: TextStyle(color: pal.success, fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('readyInstallButton'),
            onPressed: () {
              if (_downloadedFilePath != null) _install(_downloadedFilePath!);
            },
            icon: const Icon(Icons.install_mobile_rounded),
            label: Text(context.tr('updateInstall')),
            style: FilledButton.styleFrom(
              backgroundColor: pal.primary,
              foregroundColor: readableOn(pal.onPrimary, [pal.primary]),
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ),
    );
  }
}
